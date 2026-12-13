# Shared kubectl completers and their cache, `use`d by k-ctx and k-pg.
# Per-boot by design — stale listings beat a slow completion.

const KCACHE_TTL = 300  # seconds
const KCACHE_PREFIX = "k"

export def k-cache-dir [] {
    $env.TMPDIR? | default "/tmp" | str trim --right --char '/'
}

def _k-cache-path [key: string] {
    $"(k-cache-dir)/($KCACHE_PREFIX)-($key).nuon"
}

export def k-cache-get [key: string] {
    let path = (_k-cache-path $key)
    if not ($path | path exists) { return null }
    let age = (((date now) - (ls $path | get modified | first)) | into int) / 1_000_000_000
    if $age > $KCACHE_TTL { return null }
    open $path
}

export def k-cache-set [key: string, values: list] {
    $values | save --force (_k-cache-path $key)
}

export def k-cache-clean [] {
    let files = (try { ls $"(k-cache-dir)/($KCACHE_PREFIX)-*.nuon" | get name } catch { [] })
    if ($files | is-empty) {
        print "No cache files found."
        return
    }
    $files | each { |f| rm --force --permanent $f }
    print $"Removed ($files | length) cache file\(s)."
}

def _k-lines [] {
    $in | complete | get stdout | lines | str trim | where { |l| $l != "" }
}

export def k-current [] {
    do { ^kubectl config current-context } | complete | get stdout | str trim
}

export def k-contexts [] {
    let cached = (k-cache-get "contexts")
    if $cached != null { return $cached }
    let result = (do { ^kubectl config get-contexts -o name } | _k-lines)
    k-cache-set "contexts" $result
    $result
}

# Takes the context explicitly — completion runs against one not yet current.
export def k-namespaces [context: string] {
    let key = $"ns-($context)"
    let cached = (k-cache-get $key)
    if $cached != null { return $cached }
    let result = (
        do { ^kubectl --context $context get namespaces -o name } | _k-lines
        | each { |l| $l | str replace "namespace/" "" }
    )
    k-cache-set $key $result
    $result
}

# Completers read the whole buffer: ["<cmd>", "<ctx>", "<partial-ns>"].
export def k-complete-namespaces-ctx [buffer: string] {
    let ctx = ($buffer | str trim | split row ' ' | where { |x| $x != "" } | get 1? | default "")
    if ($ctx | is-empty) { return [] }
    k-namespaces $ctx
}
