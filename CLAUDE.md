# CLAUDE.md

Personal macOS dotfiles managed by **chezmoi**. Source dir `~/dev-zone/dotfiles`
(set in `~/.config/chezmoi/chezmoi.toml`); `dot_` prefixes map to `~/.`. Shell is
**Nushell**, prompt starship, terminal cmux (libghostty; reads `dot_config/ghostty/config`). Packages pinned in `Brewfile`.

The files here are heavily commented — read the one you're changing rather than
looking for a description of it in this file. Topic rules load from `.claude/rules/`
when you touch matching files.

## Before starting work

```sh
make -C ~/dev-zone/dotfiles drift   # $HOME files edited directly, which apply would overwrite
make -C ~/dev-zone/dotfiles diff    # pending source → $HOME changes
git status
```

Resolve drift with `make re-add` first; otherwise `make apply` refuses to run.
Commit straight to `main` — no feature branches. Don't push unless asked.

`dot-check` is the interactive-Nushell equivalent (`dot-*` is the dotfiles
command family: `dot-ask`, `dot-check`, `dot-diff`), but autoloads don't fire
for agents — use the `make` targets.

The sandbox and the ban on bypass-permissions mode are pinned by
`etc/claude-managed-settings.json`, installed root-owned next to `/etc/hosts`
(a user-settings key could be edited away); the sandbox pin makes Claude Code ignore a repo's
`excludedCommands`, so `make` targets and `pgrep` live in the user settings
template instead, pinned to this repo: call them as
`make -C ~/dev-zone/dotfiles <target>`. They match the whole call text — run
them alone, not chained with `&&` or redirected. Every `make` call asks the
user first, since it runs repo-editable templates unsandboxed: list the changed
files (`git status`) before running one. `hs` and `osascript` stay
sandboxed on purpose, where they misreport running apps as not running: ask the
user to run them with `!`.

Agents cannot write the sandbox's `denyWrite` paths from Bash: the Claude
config sources, `.chezmoitemplates`, `.chezmoiscripts`, `scripts/`,
`etc/`, `dot_local/bin/`, `Makefile` and `.claude/`, plus their deployed
copies (`~/.claude`, `~/.claude-work`, `~/.local/bin`). Change the sources only with the Edit tool,
which the sandbox does not cover and which prompts the user via `permissions.ask`.
The `chezmoi.toml` data file is unreadable from Bash too, so `chezmoi
execute-template` and `chezmoi diff` only run through the `make` targets.

## Commands

`make` lists the everyday targets; the rest are mostly internal steps of `apply` and `update`.
After changing files, run `bash scripts/ci-check.sh` before finishing: it (also the GitHub CI)
renders the repo with no `[data]` and lints it, and runs in the sandbox. Full validation is
`make apply` and using the resulting shell.
**Never run bare `chezmoi apply`**: it bypasses the drift guard.

`make apply` links `scripts/git-hooks/` into `.git/hooks`: `leak-check.nu` greps for every
`[data]` value. Under the sandbox pre-commit only warns and pre-push fails — the user pushes.

Two hidden targets are occasionally needed by hand: `make update-integrations`
(regenerates `vendor/autoload/*.nu`; chezmoi re-runs a `run_onchange_*` script
only when the script's own content changes) and `make trust-taps` (`brew bundle cleanup
--force` silently deletes `~/.homebrew/trust.json`).

`make apply` hard-requires chezmoi, brew, nu (`REQUIRED_TOOLS` in the Makefile).
Everything else is opportunistic: a `run_*` script needing a third-party tool
guards it with `command -v <tool> || { echo skipping; exit 0; }` so a fresh
machine can apply before the Brewfile run finishes.

## Scripts

`run_*` scripts live in `.chezmoiscripts/`, numbered in steps of 10;
**renaming re-runs a script**, so insert rather than renumber. Ordering and
re-execution semantics are chezmoi's (`run_once_before`, `run_onchange_after`, …)
— each script's header comment explains what it does and why. `chezmoi state delete-bucket --bucket=scriptState` re-triggers `run_once_*`.

`Brewfile` is generated from `Brewfile.tmpl` and gitignored; the template is the
source of truth. Both, plus `README.md`, are in `.chezmoiignore`.

## Templating and private data

Treat the repo as public. Anything identifying the employer, internal hosts or the
user personally lives in `~/.config/chezmoi/chezmoi.toml` under `[data]`, outside
this repo. Templates use `{{ if index . "key" }}…{{ end }}` so a missing key
collapses the section and forks render public-safe.

The full key table is in `docs/bootstrap.md` (§ Per-machine `[data]` keys) —
update it there when adding one. Adding a key: `git mv` the file to `*.tmpl`,
wrap the block, add the key locally, document it, `make apply`, verify drift = 0.
To debug a template, ask the user to run `chezmoi execute-template < path/to/file.tmpl`
with `!`.

## Tools agents reach for that aren't here

Check with `command -v` before assuming; don't `brew install` a missing one to
finish a task, and don't fall back to hand-rolling what a present tool does.

- **gRPC: `buf curl`, never `grpcurl`** — `grpcurl` and `protoc` are absent and
  stay absent. `buf` covers calling (`buf curl`), codegen (`buf generate`,
  driving the `protoc-gen-*` plugins in `Brewfile.tmpl`), `lint`, `format` and
  `breaking`. A server without reflection needs `--schema <dir-or-image>`.
- **HTTP: `curl`** — no `httpie`/`xh`/`wget`. Bruno (cask) is the GUI.
- **No `mysql`/`redis-cli`** — reach those through the container or TablePlus.
  `psql`/`pg_dump` come from keg-only `libpq`.
- **No GNU coreutils** — `sed`, `date` and `awk` are BSD, with no `g`-prefixed
  twins. BSD `sed -i` requires an argument: `sed -i ''`.
- **`fd`/`rg` over `find`/`grep`**, and no `tree` (`lt` is `eza --tree`).
- **`docker`, `kubectl` and `docker-compose` come from OrbStack**, not Docker
  Desktop or the `kubernetes-cli` formula — a PATH ordering change silently
  swaps which binary wins.
- **No host PHP** — all PHP goes through the project's docker image via
  `d-php`/`d-make`/`d-composer`/`d-sh`.

## Out of chezmoi's reach

- **Manual installs** — vendor-pkg and Mac App Store apps, in
  `docs/manual-installs.md`. `mas` was rejected (Apple ID / 2FA friction).
- **macOS preferences** are automated separately, in
  `run_onchange_after_090-apply-defaults.sh` — add a tweak there when you find
  yourself setting it on every fresh mac.
- **Root-owned files** (`/etc/hosts`, `/etc/resolver/*`, Claude's managed settings) come from
  `etc/` via sudo scripts; `scripts/root-files.nu check|diff` is the drift view
  and `make restore` rewrites them.

## Editing conventions

- Comments keep only the non-recoverable why; leave self-explanatory settings
  uncommented.
- Edit the **generation script**, not the generated file in `vendor/autoload/`.
