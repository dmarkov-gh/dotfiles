#!/usr/bin/env nu
# Daily read-only audit of this repo. `run` is called hourly by patrol and decides itself whether one is due;
# `status --json` is what patrol shows; the findings are fixed only by a session here, through /fix-audit.

const REPO = (path self ..)
const CHANGELOG = "https://raw.githubusercontent.com/anthropics/claude-code/main/CHANGELOG.md"
const ADVISORIES = "https://api.github.com/repos/anthropics/claude-code/security-advisories?per_page=15"
const DOCS = ["code.claude.com" "docs.brew.sh" "www.chezmoi.io" "www.nushell.sh"]
# A version's section runs to 20 KB.
const FIRST_RUN_VERSIONS = 5

const SCHEMA = {
    type: object
    additionalProperties: false
    required: [findings]
    properties: {
        findings: {
            type: array
            items: {
                type: object
                additionalProperties: false
                required: [id area severity title file evidence source action]
                properties: {
                    id: { type: string, pattern: "^[a-z0-9]+(-[a-z0-9]+)*$" }
                    area: { enum: [claude security packages docs] }
                    severity: { enum: [high medium low] }
                    title: { type: string }
                    file: { type: string }
                    evidence: { type: string }
                    source: { type: string }
                    action: { type: string }
                }
            }
        }
    }
}

def _state_dir []: nothing -> string {
    $env.DOTFILES_AUDIT_DIR? | default ($env.HOME | path join ".local/state/dotfiles-audit")
}

def _load [name: string]: nothing -> record {
    let f = (_state_dir | path join $name)
    if ($f | path exists) { open $f } else { {} }
}

# Renamed into place: patrol reads it while a run writes.
def _save [name: string]: record -> nothing {
    let f = (_state_dir | path join $name)
    mkdir (_state_dir)
    $in | to json | save -f $"($f).tmp"
    mv -f $"($f).tmp" $f
}

def _older [at: any, age: duration]: nothing -> bool {
    $at == null or ((date now) - ($at | into datetime)) > $age
}

# Runs a probe; a failed one is listed in `unchecked`, never read as "nothing found".
def _probe [name: string, run: closure]: nothing -> record {
    try { { name: $name, ok: true, value: (do $run) } } catch { |e| { name: $name, ok: false, error: $e.msg } }
}

def _curl [url: string]: nothing -> string {
    let r = (^curl -fsSL --max-time 30 $url | complete)
    if $r.exit_code != 0 { error make { msg: ($r.stderr | str trim) } }
    $r.stdout
}

# Changelog sections newer than `since`, or the latest few when it is unknown.
def _changelog [since: any]: nothing -> record {
    let sections = (
        _curl $CHANGELOG | split row "\n## " | skip 1
        | each { |s| { version: ($s | lines | first | str trim), text: $s } }
    )
    if ($sections | is-empty) { error make { msg: "no version headings in the changelog" } }
    let known = ($since != null and $since in $sections.version)
    let new = if $known { $sections | take while { |s| $s.version != $since } } else { $sections | first $FIRST_RUN_VERSIONS }
    { latest: ($sections | first | get version), new: $new }
}

# Anonymous calls share 60 an hour per IP, so a refused one goes through gh's login.
def _advisories []: nothing -> list<any> {
    let body = (try { _curl $ADVISORIES } catch { |e|
        let r = (try { ^gh api $ADVISORIES | complete } catch { { exit_code: 127 } })
        if $r.exit_code != 0 { error make { msg: $"($e.msg); gh api failed too" } }
        $r.stdout
    })
    $body | from json | each { |a| {
        id: $a.ghsa_id, severity: $a.severity, published: $a.published_at, summary: $a.summary,
        affected: ($a.vulnerabilities | each { |v| { package: $v.package?.name?, range: $v.vulnerable_version_range?, patched: $v.patched_versions? } })
    } }
}

# Only major bumps: the rest is `make update`'s routine.
def _packages []: nothing -> record {
    let outdated = (^brew outdated --json=v2 | complete)
    if $outdated.exit_code != 0 { error make { msg: ($outdated.stderr | str trim) } }
    let info = (^brew info --json=v2 --installed | complete)
    if $info.exit_code != 0 { error make { msg: ($info.stderr | str trim) } }
    let o = ($outdated.stdout | from json)
    let i = ($info.stdout | from json)
    {
        major: (
            $o.formulae ++ $o.casks
            | each { |p| { name: $p.name, installed: ($p.installed_versions | last), latest: $p.current_version } }
            | where { |p| ($p.installed | split row '.' | first) != ($p.latest | split row '.' | first) }
        )
        retired: (
            ($i.formulae | each { |f| $f | insert id $f.name }) ++ ($i.casks | each { |c| $c | insert id $c.token })
            | where { |p| ($p.deprecated? | default false) or ($p.disabled? | default false) }
            | each { |p| { name: $p.id, disabled: ($p.disabled? | default false), reason: ($p.deprecation_reason? | default $p.disable_reason?) } }
        )
    }
}

def _repo []: nothing -> record {
    let head = (^git -C $REPO rev-parse HEAD | str trim)
    let edits = (^git -C $REPO diff HEAD | hash sha256)
    let health = (^$nu.current-exe ($REPO | path join "scripts/dotfiles-status-json.nu") | from json)
    if not $health.probes_ok { error make { msg: "drift or root-file probe failed (agent sandbox?)" } }
    { head: $head, edits: $edits, drift: $health.drift.files.path, root_files: ($health.root_files.differing | each { |f| $f.target }) }
}

def _facts [since: any]: nothing -> record {
    let probes = [
        (_probe claude { ^claude --version | split row ' ' | first })
        (_probe changelog { _changelog $since })
        (_probe advisories { _advisories })
        (_probe packages { _packages })
        (_probe repo { _repo })
    ]
    {
        facts: ($probes | where ok | reduce -f {} { |p, acc| $acc | insert $p.name $p.value })
        unchecked: ($probes | where not ok | each { |p| $"($p.name): ($p.error)" })
    }
}

def _fingerprint [facts: record]: nothing -> string {
    $facts | update changelog? { |f| $f.changelog?.latest? } | to json --raw | hash sha256
}

# The id carries the model, so muting it after a run holds until the next model.
def _doctor [model: any]: nothing -> list<any> {
    if $model == null { return [] }
    [{
        id: $"prompt-audit-($model | str replace -a '.' '-')", area: docs, severity: low
        title: $"Run the prompt audit for ($model)", file: "CLAUDE.md:1"
        evidence: $"the audit ran on ($model), and no prompt audit is recorded for it"
        source: "scripts/audit.nu", action: "Run `/doctor prompt-audit` in a session here, then mute this finding"
    }]
}

def _ask [facts: record, previous: list<any>, full: bool]: nothing -> record {
    let prompt = ([
        (open --raw ($REPO | path join "scripts/audit-prompt.md"))
        $"Mode: (if $full { 'full' } else { 'changes' })"
        $"<previous-findings>\n($previous | to json)\n</previous-findings>"
        $"<facts>\n($facts | to json)\n</facts>"
    ] | str join "\n\n")
    let settings = { permissions: { allow: ($DOCS | each { |d| $"WebFetch\(domain:($d))" }) } }
    hide-env -i CLAUDECODE CLAUDE_CONFIG_DIR
    cd $REPO
    let r = (
        $prompt | ^claude -p --restricted --strict-mcp-config --no-session-persistence --permission-prompts none
            --tools "Read,Grep,Glob,WebFetch" --settings ($settings | to json --raw)
            --model opus --effort medium --max-budget-usd 5
            --output-format json --json-schema ($SCHEMA | to json --raw)
        | complete
    )
    let out = (try { $r.stdout | from json } catch { {} })
    if $r.exit_code != 0 or ($out.is_error? | default true) or $out.structured_output? == null {
        let why = ([$out.result? $r.stderr $r.stdout] | compact --empty | append "no output" | first | into string)
        error make { msg: $"claude exited ($r.exit_code): ($why | str substring 0..300)" }
    }
    let models = ($out.modelUsage? | default {} | columns | where { |m| $m starts-with "claude-opus-" } | sort)
    {
        findings: $out.structured_output.findings
        model: (if ($models | is-empty) { null } else { $models | last | str replace -r '\[.*$' '' })
    }
}

# Findings with no decision standing: `mute` is for good, `later` until a date, `fixed` until the next audit.
def _open [report: record]: nothing -> list<any> {
    let decisions = (_load decisions.json)
    $report.findings? | default [] | where { |f|
        let d = ($decisions | get -o $f.id)
        match $d.action? {
            "mute" => false
            "later" => (($d.until | into datetime) <= (date now))
            "fixed" => (($d.at | into datetime) < ($report.audited_at | into datetime))
            _ => true
        }
    }
}

# The raw input of an audit.
def "main facts" []: nothing -> string { _facts (_load report.json).changelog? | to json }

# Audits when a day has passed and something changed, or a week since the last full audit; a skipped source is
# retried after 4 hours.
def "main run" [--force]: nothing -> nothing {
    let old = (_load report.json)
    let wait = (if ($old.unchecked? | is-empty) { 24hr } else { 4hr })
    let due = ((_older $old.checked_at? $wait) and (_older $old.attempt_at? 4hr))
    if not ($force or $due) { print "not due"; return }

    let now = (date now | format date "%+")
    $old | upsert attempt_at $now | _save report.json
    let r = (_facts $old.changelog?)
    let full = ($force or (_older $old.full_at? 7day))
    let fingerprint = (_fingerprint $r.facts)
    if not $full and $fingerprint == $old.fingerprint? {
        $old | merge { attempt_at: $now, checked_at: $now, unchecked: $r.unchecked, error: null } | _save report.json
        print "nothing changed"
        return
    }

    let previous = ($old.findings? | default [] | where { |f| not ($f.id starts-with "prompt-audit-") })
    let answer = try { _ask $r.facts $previous $full } catch { |e|
        $old | merge { attempt_at: $now, error: $e.msg } | _save report.json
        print -e $e.msg
        exit 1
    }
    let findings = ($answer.findings ++ (_doctor $answer.model))
    {
        attempt_at: $now, checked_at: $now, audited_at: $now
        full_at: (if $full { $now } else { $old.full_at? })
        changelog: ($r.facts.changelog?.latest? | default $old.changelog?)
        fingerprint: $fingerprint, unchecked: $r.unchecked, error: null, findings: $findings
    } | _save report.json
    print $"($findings | length) findings"
}

# What the audit found and is still undecided; `decisions.json` is read beside the report.
def "main status" [path?: path, --json]: nothing -> any {
    let path = ($path | default (_state_dir | path join report.json))
    $env.DOTFILES_AUDIT_DIR = ($path | path dirname)
    let report = (_load ($path | path basename))
    let s = {
        fix: $"cd ($REPO); claude \"/fix-audit ($path)\""
        checked_at: $report.checked_at?
        audited_at: $report.audited_at?
        stale: (_older $report.checked_at? 48hr)
        error: $report.error?
        unchecked: ($report.unchecked? | default [])
        findings: (_open $report)
    }
    if $json { $s | to json --raw } else { $s }
}

def main [] { help main }
