.PHONY: help apply diff drift status hooks leak-check re-add restore update update-go-tools update-nu-plugins update-integrations trust-taps bootstrap-plugins state-stale check-tools

.DEFAULT_GOAL := help
.DELETE_ON_ERROR:

# Lists targets carrying a `## ` comment; the rest are internal steps of these.
help:
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / \
		{printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

# Brewfile.tmpl is the source of truth; the rendered, .gitignored Brewfile holds private entries.
# Re-rendered every time: chezmoi.toml data changes leave the template's mtime alone.
Brewfile: Brewfile.tmpl check-tools
	chezmoi execute-template < Brewfile.tmpl > $@.tmp && mv $@.tmp $@

# `binary:install-hint`; the hint is shown verbatim, so keep it copy-pasteable.
# nu's formula is `nushell`; brew can only bootstrap via its installer URL.
REQUIRED_TOOLS := \
	chezmoi:'brew install chezmoi' \
	brew:'see https://brew.sh' \
	nu:'brew install nushell'

check-tools:
	@missing=""; \
	for spec in $(REQUIRED_TOOLS); do \
		bin=$${spec%%:*}; hint=$${spec#*:}; \
		if ! command -v $$bin >/dev/null 2>&1; then \
			missing="$$missing\n   - $$bin\n     ↳ $$hint"; \
		fi; \
	done; \
	if [ -n "$$missing" ]; then \
		printf "\nERROR: required tools missing — \`make apply\` cannot run.\n%b\n\nInstall them and retry.\n\n" "$$missing"; \
		exit 1; \
	fi

# Never bare `chezmoi apply`: this gates on drift. `chezmoi status` shows `M` for both
# "target drifted" and "source ahead", so scripts/check-drift.nu compares chezmoi's state hashes.
apply: Brewfile ## Deploy source → $HOME (aborts on drift)
	@nu scripts/check-drift.nu --fail
	chezmoi apply
	@$(MAKE) --no-print-directory hooks
	@[ -f "$$HOME/.config/nushell/plugin.msgpackz" ] || \
		echo "note: nu plugins not registered — run 'make bootstrap-plugins' (needs 'rustup default stable' first)"

diff: ## Preview what `make apply` would write
	chezmoi diff

drift: ## Show $HOME files edited without updating source
	@drift=$$(nu scripts/check-drift.nu); \
	if [ -n "$$drift" ]; then \
		echo "$$drift"; \
		echo ""; \
		chezmoi diff --reverse; \
	else \
		echo "No drift — \$$HOME matches chezmoi's last-applied state."; \
	fi
	@root=$$(nu scripts/root-files.nu check); \
	if [ -n "$$root" ]; then \
		echo ""; \
		echo "Root-owned targets (not managed by chezmoi; 'make restore' rewrites them):"; \
		echo "$$root"; \
	fi

status:
	chezmoi status

# chmod too: the agent sandbox cannot set the exec bit on files it writes under scripts/.
hooks:
	@for h in scripts/git-hooks/*; do chmod +x "$$h"; ln -sf "../../$$h" ".git/hooks/$$(basename "$$h")"; done

leak-check: ## Scan the index and history for private chezmoi values
	@nu scripts/leak-check.nu

re-add: ## Pull deployed-side edits back into source (resolves drift)
	chezmoi re-add
	@root=$$(nu scripts/root-files.nu check); \
	if [ -n "$$root" ]; then \
		echo ""; \
		echo "NOT re-added — root-owned, outside chezmoi's reach. Copy by hand to keep:"; \
		echo "$$root"; \
	fi

# Mirror image of re-add: that resolves drift by keeping the $HOME edits, this
# one by discarding them. --force skips apply's per-file prompt, which under
# make has no TTY anyway. /etc/hosts rides along because its run_onchange script
# only fires when etc/hosts itself changes — kubefwd's edits are invisible to it.
# The Claude managed-settings file rides along for the same reason.
restore: Brewfile ## Discard $HOME edits — force source → $HOME
	@drift=$$(nu scripts/check-drift.nu); \
	if [ -n "$$drift" ]; then \
		echo ""; \
		echo "These \$$HOME files drifted and will be OVERWRITTEN from source:"; \
		echo ""; \
		echo "$$drift"; \
		echo ""; \
	else \
		echo "No drift — apply --force will be a no-op for managed files."; \
	fi; \
	printf "Discard those edits? [y/N] "; \
	read ans || true; \
	case "$$ans" in [yY]*) ;; *) echo "Aborted."; exit 1;; esac
	chezmoi apply --force
	@chezmoi execute-template < .chezmoiscripts/run_onchange_after_100-apply-etc-hosts.sh.tmpl | bash
	@chezmoi execute-template < .chezmoiscripts/run_onchange_after_120-apply-etc-resolver.sh.tmpl | bash
	@chezmoi execute-template < .chezmoiscripts/run_onchange_after_130-apply-claude-managed-settings.sh.tmpl | bash

# Harmless, but drift detection ignores them — the only place they surface.
state-stale:
	@nu scripts/check-state-stale.nu

# `brew bundle cleanup --force` silently deletes ~/.homebrew/trust.json, so
# trust-taps runs both before the bundle and after the cleanup that wipes it.
update: Brewfile apply ## Update everything: brew, Go tools, nu plugins, integrations
	brew update
	@$(MAKE) --no-print-directory trust-taps
	brew bundle install --file=Brewfile
	brew bundle cleanup --file=Brewfile --force
	@$(MAKE) --no-print-directory trust-taps
	@$(MAKE) --no-print-directory update-go-tools
	@$(MAKE) --no-print-directory update-nu-plugins

# `brew bundle` only checks these binaries exist, so a Go upgrade leaves them
# built by the old toolchain — which dlv rejects. List comes from the Brewfile.
update-go-tools: Brewfile
	@command -v go >/dev/null 2>&1 || { echo "go not installed; skipping"; exit 0; }; \
	failed=""; \
	for mod in $$(grep '^go "' Brewfile | sed 's/^go "//; s/"$$//'); do \
		echo "==> $$mod"; \
		go install "$$mod@latest" || failed="$$failed $$mod"; \
	done; \
	if [ -n "$$failed" ]; then \
		echo ""; \
		echo "WARNING: these Go tools did not build:"; \
		for mod in $$failed; do echo "  - $$mod"; done; \
		echo "A private module here usually means the VPN is down."; \
	fi

# Renders the run_onchange trust script rather than duplicating its tap list;
# chezmoi only re-runs that script when Brewfile.tmpl changes.
trust-taps:
	@chezmoi execute-template < .chezmoiscripts/run_onchange_before_010-trust-brew-taps.sh.tmpl | bash

# cargo has no built-in upgrade; cargo-update adds one. Re-registers each
# plugin afterwards — a rebuilt binary keeps its path but not its registration.
update-nu-plugins:
	@command -v cargo-install-update >/dev/null 2>&1 || { echo "cargo-update not installed; skipping"; exit 0; }; \
	if command -v rustup >/dev/null 2>&1; then rustup update stable; fi; \
	cargo install-update -- nu_plugin_gstat nu_plugin_query nu_plugin_polars; \
	for p in nu_plugin_gstat nu_plugin_query nu_plugin_polars; do \
		[ -x "$$HOME/.cargo/bin/$$p" ] && nu -c "plugin add ~/.cargo/bin/$$p"; \
	done; \
	$(MAKE) --no-print-directory update-integrations

# Run directly: chezmoi re-runs the script only when its own content changes,
# never after a tool upgrade.
update-integrations:
	bash .chezmoiscripts/run_onchange_after_040-generate-nushell-integrations.sh

# Run AFTER `make apply` + `brew bundle install`. Deliberately NOT `--locked`:
# the published lockfiles pin transitive deps that fail to build on a newer
# rustc (nu_plugin_polars 0.114 pins ethnum 1.5.2 → E0512 on rustc 1.97).
# If an unpinned build ever breaks instead, try `--locked` first.
# Installed independently so one failure doesn't cost the others.
bootstrap-plugins: ## Install nu plugins (gstat, query, polars) on a fresh machine
	@failed=""; \
	for p in nu_plugin_gstat nu_plugin_query nu_plugin_polars; do \
		echo "==> $$p"; \
		if cargo install $$p; then \
			nu -c "plugin add ~/.cargo/bin/$$p"; \
		else \
			failed="$$failed $$p"; \
		fi; \
	done; \
	if [ -n "$$failed" ]; then \
		echo ""; \
		echo "WARNING: these plugins did not build:$$failed"; \
		echo "The others are registered and usable. Retry a failed one with:"; \
		echo "  cargo install <name> && nu -c 'plugin add ~/.cargo/bin/<name>'"; \
	fi
	@echo "Restart your shell, then run 'plugin list' to verify."
