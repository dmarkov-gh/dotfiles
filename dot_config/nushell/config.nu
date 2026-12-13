# Nushell configuration. Loaded after env.nu.
# Docs: https://www.nushell.sh/book/configuration.html

$env.config.show_banner = false

$env.config.table.header_on_separator = true

# Fixed ISO-ish format; the locale default varies by machine and breaks grep/awk.
$env.config.datetime_format.normal = "%Y-%m-%d %H:%M:%S"

# `rm` routes deletes through the macOS Trash. Slower for very large deletes;
# override per-call with `rm --permanent`.
$env.config.rm.always_trash = true

# Kitty keyboard protocol (Ghostty supports it): distinct Ctrl+i vs Tab,
# Ctrl+m vs Enter, and unambiguous modifier+arrow keys in TUIs.
$env.config.use_kitty_protocol = true

# `--wait` is mandatory: Zed's CLI returns immediately, which would race
# nushell into reading the buffer file before edits are saved.
$env.config.buffer_editor = ["zed", "--wait"]

# --- History ---
# sqlite stores cwd, exit status and duration per command; plaintext doesn't.
$env.config.history.file_format = "sqlite"
# Up arrow sees only this session; all sessions still write one sqlite file.
$env.config.history.isolation = true

$env.config.completions.algorithm = "fuzzy"

# Set explicitly so the shell doesn't override the terminal's block cursor.
$env.config.cursor_shape.emacs = "block"

# No `plugin use` here: it is a parser keyword, so a missing registry would abort this whole
# file at parse time. They live in the generated vendor/autoload/plugins.nu instead.

# Ctrl+R is not bound here: atuin's vendor/autoload script installs its own
# keybinding and full-screen search UI.

# --- Hooks ---
# Fires on every directory change, including transient cd's — keep it cheap.
# Named record, so re-sourcing replaces rather than stacks; append-only.
$env.config.hooks.env_change.PWD = (
    $env.config.hooks.env_change.PWD?
    | default []
    | where { |h| not (($h | describe | str starts-with "record") and ($h.name? == "project-banner")) }
    | append {
    name: "project-banner"
    code: {|before, after|
    # `try`: a malformed manifest must not error on every cd.
    if ($after | path join "package.json" | path exists) {
        let pkg = (try { open ($after | path join "package.json") } catch { {} })
        print $"📦 ($pkg.name? | default '?')@($pkg.version? | default '?')"
    }
    if ($after | path join "go.mod" | path exists) {
        let first_line = (open ($after | path join "go.mod") | lines | first)
        print $"🐹 ($first_line)"
    }
    # PEP 621 [project] block; poetry-only [tool.poetry] files are skipped.
    if ($after | path join "pyproject.toml" | path exists) {
        let py = (try { open ($after | path join "pyproject.toml") } catch { {} })
        let proj = ($py.project? | default {})
        let name = ($proj.name? | default '?')
        let version = ($proj.version? | default '?')
        print $"🐍 ($name)@($version)"
    }
    # Workspace roots have [workspace] and no [package] — silently skipped.
    if ($after | path join "Cargo.toml" | path exists) {
        let cargo = (try { open ($after | path join "Cargo.toml") } catch { {} })
        if ($cargo.package? | is-not-empty) {
            let name = ($cargo.package.name? | default '?')
            let version = ($cargo.package.version? | default '?')
            print $"🦀 ($name)@($version)"
        }
    }
    }
    }
)

# Nushell loads autoload/ itself, but without `use` this module's `main` is not `mac-finder-ds`.
use ~/.config/nushell/autoload/mac-finder-ds.nu *
