---
paths:
  - "dot_config/nushell/**"
---

# Nushell gotchas

Load order: `env.nu` → `config.nu` → `vendor/autoload/*.nu` (generated) →
`autoload/*.nu`, found through the `~/Library/Application Support/nushell`
symlink. Don't `source` either directory from `config.nu`: it would load twice.

- **Don't shadow `ls`, `cat`, `open`** — builtins return structured data.
- **`def --env`** is required to mutate the caller's PWD or env.
- **Hook-installing modules must append** (`default [] | append {…}`), never
  overwrite, or they silently disable existing hooks. Vendor hooks run first, so
  `orphan-guard.nu` alone prepends, to get ahead of atuin's.
- **`plugin use` lines must NOT go in `config.nu`.** It's a parser keyword: on a
  machine without the registry the whole config aborts at parse time and every
  new shell opens broken. An `if ... | path exists` guard does not help. They're
  generated into `vendor/autoload/plugins.nu` only when the registry exists.
- Two parallel histories by design: nushell's SQLite (Up arrow) and atuin
  (Ctrl+R). Both record everything. Don't consolidate.
- Plugins are `cargo install`ed, registered in a binary registry outside chezmoi.
  `make bootstrap-plugins` on a new machine (needs `rustup default stable`);
  deliberately no `--locked` — published lockfiles pin transitive deps that fail
  on newer rustc.
