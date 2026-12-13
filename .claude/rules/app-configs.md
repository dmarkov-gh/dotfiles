---
paths:
  - "dot_config/cmux/**"
  - "dot_hammerspoon/**"
  - "dot_config/nushell/env.nu.tmpl"
  - "dot_config/zed/**"
  - "dot_config/k9s/**"
  - "dot_config/private_karabiner/**"
  - "private_dot_ssh/**"
---

# cmux

Its socket accepts only processes started inside cmux, so Hammerspoon drives it
by keystrokes, never the CLI. Its `claude`/`codex` wrappers inject cmux's hooks
from a PATH shim, which `env.nu.tmpl` must keep ahead of `~/.local/bin`.
Settings live in `cmux.json`, which cmux mirrors into its plist, not the reverse.

# Mode-matching (`private_` prefix)

`private_` normally means "secret", but several places use it purely to match a
mode the app itself writes: `dot_config/zed/private_settings.json`,
`dot_config/cmux/private_cmux.json` and `dot_config/k9s/private_*` (rewritten 0600),
`dot_config/private_karabiner/` and `private_dot_ssh/` (0700 dirs). A
mismatch makes chezmoi stop and ask, which under `make apply` has no TTY and
aborts with `could not open a new TTY`. Don't "normalise" these to 0644.

`check-drift.nu` compares file modes only, so a directory-mode mismatch passes
`make drift` and still breaks apply.
