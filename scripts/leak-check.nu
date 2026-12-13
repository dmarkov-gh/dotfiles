#!/usr/bin/env nu
# Fails when the index (and, without --staged, any commit) contains a private chezmoi [data] value.
# --soft only warns where the data is unreadable, as under the agent sandbox.

const PUBLIC = ["github.com" "gitlab.com" "gmail.com" "icloud.com" "example.com" "localhost" "127.0.0.1" "privaterelay.appleid.com"]
# Labels, paths and public keys: they recur in tracked files without identifying anyone.
const SKIP_KEYS = ["chezmoi" "name" "dir" "signFormat" "chatLanguage" "claudeWorkDirs" "options" "gitSigningKey" "signingKey" "leakCheckAllow"]

def _strings []: any -> list<string> {
    let v = $in
    let t = ($v | describe)
    if $t == "string" {
        [$v]
    } else if ($t | str starts-with "record") {
        $v | transpose k v | where k not-in $SKIP_KEYS | each { |r| $r.v | _strings } | flatten
    } else if ($t | str starts-with "list") or ($t | str starts-with "table") {
        $v | each { |x| $x | _strings } | flatten
    } else { [] }
}

# Multi-word values contribute the whole phrase plus only their host/IP/email-looking words.
def _tokens [s: string]: nothing -> list<string> {
    let words = ($s | split row -r '\s+' | where $it != "")
    let multi = ($words | length) > 1
    let picked = (if $multi { $words | where $it =~ '[.@0-9]' } else { $words })
    $picked
    | each { |w|
        let w = ($w | str replace -r '^[a-z]+://' '' | str replace -r '^\*\.' '' | str trim --right --char '/')
        let host = ($w | split row '@' | last | split row '/' | first | split row ':' | first)
        let labels = ($host | split row '.')
        [$w $host] ++ (if ($labels | length) >= 3 { [($labels | last 2 | str join '.')] } else { [] })
    }
    | flatten
    | append (if $multi { [$s] } else { [] })
}

def _grep [repo: string, pf: string, args: list<string>, fields: int]: nothing -> list<string> {
    do { ^git -C $repo grep -n -I -F -i -w -f $pf ...$args } | complete | get stdout | lines
    | each { |l| $l | split row ':' | first $fields | str join ':' }
}

def main [--staged, --soft] {
    let r = (try { do { ^chezmoi data --format json } | complete } catch { { exit_code: 127 } })
    if $r.exit_code != 0 {
        let msg = "chezmoi data is unreadable (agent sandbox?), so private values went unchecked"
        if $soft { print -e $"leak-check warning: ($msg)"; return }
        print -e $"leak-check: ($msg); run it from your own terminal."
        exit 1
    }
    let data = ($r.stdout | from json)
    let allow = ($PUBLIC ++ ($data.leakCheckAllow? | default []) | str lowercase)
    let patterns = (
        $data | _strings | each { |s| _tokens $s } | flatten | str trim
        | where { |p| ($p | str length) >= 4 and not ($p starts-with "~") and not ($p starts-with "/") }
        | where { |p| ($p | str lowercase | split row ':' | first) not-in $allow }
        | uniq
    )
    if ($patterns | is-empty) { return }

    let repo = ($env.FILE_PWD | path dirname)
    let pf = (mktemp -t leak-check.XXXXXX)
    $patterns | str join "\n" | save -f $pf
    let revs = (if $staged { [] } else { ^git -C $repo rev-list --all | lines })
    let hits = (
        (_grep $repo $pf ["--cached"] 2)
        | append (if ($revs | is-empty) { [] } else { _grep $repo $pf $revs 3 | each { |h| $h | str replace -r '^([0-9a-f]{8})[0-9a-f]+' '$1' } | uniq })
    )
    rm -f $pf

    if ($hits | is-not-empty) {
        print -e "leak-check: private chezmoi values found at:"
        $hits | each { |h| print -e $"  ($h)" } | ignore
        print -e "Move them into chezmoi data, or list a deliberately public value in leakCheckAllow."
        exit 1
    }
    if not $staged { print "No private chezmoi values in the index or history." }
}
