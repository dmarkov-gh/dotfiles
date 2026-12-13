#!/usr/bin/env bash
# Renders the repo with no [data] into a scratch $HOME, as a fork sees it, and lints the result.
# A missing optional linter is skipped locally but fails under CI.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-ci.XXXXXX")"
trap 'rm -rf "$work"' EXIT
home="$work/home"
mkdir -p "$home" "$work/scripts"
printf 'sourceDir = "%s"\n' "$repo" >"$work/chezmoi.toml"
cm() { chezmoi --config "$work/chezmoi.toml" --persistent-state "$work/state.boltdb" --no-tty "$@"; }

need() {
    command -v "$1" >/dev/null 2>&1 && return 0
    [ -n "${CI:-}" ] && { echo "missing: $1" >&2; exit 1; }
    echo "skip: $1 not installed"
    return 1
}

echo "==> chezmoi apply into a scratch \$HOME"
cm apply --destination "$home" --exclude scripts,externals
cm execute-template <"$repo/.chezmoiexternal.toml" | nu --stdin -c 'from toml | ignore'

echo "==> nushell config loads"
HOME="$home" nu --config "$home/.config/nushell/config.nu" \
    --env-config "$home/.config/nushell/env.nu" -c 'ignore'
for f in "$repo"/scripts/*.nu; do
    [ "$(nu -c "nu-check '$f'")" = "true" ] || { echo "nu-check failed: $f" >&2; exit 1; }
done

echo "==> shellcheck"
for s in "$repo"/.chezmoiscripts/*; do
    out="$work/scripts/$(basename "${s%.tmpl}")"
    case "$s" in
        *.tmpl) cm execute-template <"$s" >"$out" ;;
        *) cp "$s" "$out" ;;
    esac
done
if need shellcheck; then
    shellcheck "$work"/scripts/* "$repo"/scripts/*.sh "$repo"/scripts/git-hooks/* \
        "$repo/dot_git-templates/hooks/executable_prepare-commit-msg" \
        "$repo/dot_local/bin/executable_claude-account" \
        "$repo/dot_config/zed/executable_new-scratch.sh"
fi

echo "==> python, lua, json, toml"
python3 -c 'import ast, sys; [ast.parse(open(f).read(), f) for f in sys.argv[1:]]' "$repo"/dot_claude/hooks/*.py
if need luac; then luac -p "$home"/.hammerspoon/*.lua; fi
for f in "$home/.claude/settings.json" "$home/.claude-work/settings.json" \
    "$home/.config/cmux/cmux.json" "$repo/etc/claude-managed-settings.json" \
    "$repo/.claude/settings.json" "$home"/.config/karabiner/assets/complex_modifications/*.json; do
    jq empty "$f" || { echo "invalid json: $f" >&2; exit 1; }
done
for f in "$home/.config/starship.toml" "$home/.config/atuin/config.toml" "$home/.config/yazi/yazi.toml"; do
    nu -c "open '$f' | ignore"
done

echo "ok"
