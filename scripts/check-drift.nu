#!/usr/bin/env nu
# Compares targets to chezmoi's state SHA256s, not `chezmoi status`, which can't tell
# drift from a source ahead. Missing targets aren't drift: `make state-stale` covers them.

# Permission bits as "644", the shape `stat -f %Lp` prints.
def _octal [n: int] {
    $n | format number | get octal | str replace "0o" ""
}

def main [--fail] {
    let state = (^chezmoi state dump | from json)
    let entries = (
        $state.entryState
        | transpose path entry
        | where entry.type in ["file" "symlink"]
        | each {|r| {
            path: $r.path,
            type: $r.entry.type,
            expected: $r.entry.contentsSHA256,
            # Decimal int (420 = 0o644). Null-safe: older entries predate it.
            mode: ($r.entry.mode? | default null)
          }}
    )

    let drifted = (
        $entries
        | par-each {|row|
            if not ($row.path | path exists --no-symlink) { return null }

            # chezmoi hashes a symlink's target string, not what it points at.
            let actual = if $row.type == "symlink" {
                ^readlink $row.path | str trim | hash sha256
            } else {
                open --raw $row.path | hash sha256
            }
            if $actual != $row.expected {
                return { path: $row.path, expected: $row.expected }
            }
            if $row.type == "symlink" { return null }

            # Real case: Zed rewrites its settings.json as 0600 where chezmoi
            # wrote 0644 — contents identical, apply still stops to prompt.
            if $row.mode != null {
                let actual_mode = (^stat -f "%Lp" $row.path | str trim)
                let expected_mode = (_octal $row.mode)
                if $actual_mode != $expected_mode {
                    return {
                        path: $row.path,
                        expected: $row.expected,
                        mode_expected: $expected_mode,
                        mode_actual: $actual_mode
                    }
                }
            }

            null
        }
        | compact
    )

    if $fail and ($drifted | is-not-empty) {
        print ""
        print "ERROR: $HOME has files that drifted from chezmoi's last-applied state:"
        print ""
    }

    # `for`, not `each`: `each` returns its collected list, which nushell
    # would render as `[null, null, …]` after the prints.
    for r in $drifted {
        if ($r | get mode_actual? | is-not-empty) {
            # Spell out mode-only drift; a bare "FAILED" reads as corruption.
            print $"($r.path): FAILED \(mode ($r.mode_actual), expected ($r.mode_expected)\)"
        } else {
            print $"($r.expected)  ($r.path): FAILED"
        }
    }

    if $fail and ($drifted | is-not-empty) {
        print ""
        print "Run 'make re-add' to pull them back into source, then retry."
        print ""
        print "For a '(mode ...)' line the contents are fine and only the"
        print "permissions moved — some tool rewrote the file with its own"
        print "umask. 're-add' handles it by renaming the source file to"
        print "'private_<name>' (chezmoi's 0600 marker), so check 'git status'"
        print "afterwards and keep the rename if that mode is what you want."
        print ""
        exit 1
    }
}
