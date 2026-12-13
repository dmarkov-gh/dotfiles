#!/usr/bin/env nu
# Root-owned targets from the sudo run_onchange scripts: outside destDir, so
# chezmoi records no hash and check-drift.nu is blind to them.
const ROOT_FILES = [
    { source: "etc/hosts.tmpl", target: "/etc/hosts" },
    { source: "etc/claude-managed-settings.json", target: "/Library/Application Support/ClaudeCode/managed-settings.json" },
]
const RESOLVER_SOURCE = "etc/resolver.tmpl"
const RESOLVER_DIR = "/etc/resolver"
const RESOLVER_MARKER = "# managed by dotfiles"

def _repo []: nothing -> string {
    $env.FILE_PWD | path dirname
}

# A `.tmpl` source is compared rendered, as the run_onchange script installs it.
def _content [path: string]: nothing -> string {
    if ($path | str ends-with ".tmpl") {
        open --raw $path | ^chezmoi execute-template
    } else {
        open --raw $path
    }
}

# Basenames, not glob paths: /etc resolves to /private/etc.
def _resolver_files [repo: string]: nothing -> list {
    let rendered = (_content ($repo | path join $RESOLVER_SOURCE) | from json)
    let names = ($rendered | columns | each { |t| $t | path basename })
    let stale = (
        (if ($RESOLVER_DIR | path exists) { ls $RESOLVER_DIR | where type == file | get name | path basename } else { [] })
        | where { |n| $n not-in $names }
        | where { |n| (try { open --raw ($RESOLVER_DIR | path join $n) | lines | first } catch { "" }) == $RESOLVER_MARKER }
        | each { |n| { target: ($RESOLVER_DIR | path join $n), body: "" } }
    )
    $rendered | transpose target body | append $stale | each { |f| $f | insert source $RESOLVER_SOURCE }
}

# `body` is set for resolver entries, whose one source renders many targets.
def _want [f: record]: nothing -> string {
    if ($f.body? != null) { $f.body } else { _content $f.src }
}

# A missing target is not divergence — the run_onchange script creates it.
def _present []: nothing -> list {
    let repo = (_repo)
    $ROOT_FILES
    | append (_resolver_files $repo)
    | each { |f| $f | merge { src: ($repo | path join $f.source) } }
    | where { |f| ($f.src | path exists) and ($f.target | path exists) }
}

# Comparing needs no sudo; only the write does.
def _check []: nothing -> list {
    _present | each { |f|
        let want = (try { _want $f | hash sha256 } catch { null })
        let have = (try { open --raw $f.target | hash sha256 } catch { null })
        if $want == null or $have == null {
            { target: $f.target, source: $f.source, unreadable: true }
        } else if $want != $have {
            { target: $f.target, source: $f.source }
        } else { null }
    } | compact
}

# Empty stdout means no divergence, matching check-drift.nu's contract.
def "main check" [--json] {
    let checked = (_check)

    if $json {
        let unreadable = ($checked | where ($it.unreadable? == true) | get target)
        return ({
            ok: ($unreadable | is-empty),
            error: (if ($unreadable | is-empty) { "" } else { $"unreadable: ($unreadable | str join ', ')" }),
            differing: ($checked | where ($it.unreadable? != true) | select target source),
        } | to json --raw)
    }

    for r in $checked {
        if ($r.unreadable? == true) {
            print $"($r.target): unreadable"
        } else {
            print $"($r.target): differs from ($r.source)"
        }
    }
}

# Unified diff per target, target first so `+` lines are what apply would write.
def "main diff" [] {
    for f in (_present) {
        let out = (_want $f | do { ^diff -u $f.target - } | complete | get stdout)
        if ($out | str trim | is-not-empty) {
            print $"── ($f.target) \(fix: make restore, needs sudo\)"
            print $out
        }
    }
}

def main [] {
    main check
}
