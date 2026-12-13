# Switching is global (writes ~/.kube/config), so k9s and other shells follow
# along — starship's [kubernetes] module is what keeps that visible.

use ~/.config/nushell/autoload/k-common.nu *

def _kctx-complete-contexts [] {
    let current = (k-current)
    k-contexts | each { |c|
        { value: $c, description: (if $c == $current { "  current" } else { "" }) }
    }
}

def _kns-complete-namespaces [] {
    let current = (k-current)
    if ($current | is-empty) { return [] }
    k-namespaces $current
}

# Built by concatenation: `[?(…)]` inside an interpolated string parses as a
# list containing a command call.
def _kctx-namespace-of [context: string] {
    let expr = ('jsonpath={.contexts[?(@.name=="' + $context + '")].context.namespace}')
    do { ^kubectl config view -o $expr } | complete | get stdout | str trim
}

def _kctx-report [context: string] {
    let ns = (_kctx-namespace-of $context)
    print $"($context) — namespace: (if ($ns | is-empty) { 'default' } else { $ns })"
}

export def "k-ctx cache clean" [] {
    k-cache-clean
}

export def "k-ctx list" [] {
    let current = (k-current)
    do { ^kubectl config get-contexts --no-headers }
    | complete | get stdout | lines
    | where { |l| $l != "" }
    | each { |l|
        # Columns: CURRENT NAME CLUSTER AUTHINFO NAMESPACE — the `*` marker is a
        # field of its own, so drop it instead of indexing past it.
        let fields = ($l | str trim | split row -r '\s+' | where { |x| $x != "*" })
        {
            current: (($fields | get 0? | default "") == $current)
            name: ($fields | get 0? | default "")
            cluster: ($fields | get 1? | default "")
            namespace: ($fields | get 3? | default "")
        }
    }
}

export def k-ns [namespace?: string@_kns-complete-namespaces] {
    if (which kubectl | is-empty) { error make { msg: "kubectl is required" } }

    let current = (k-current)
    if ($current | is-empty) { error make { msg: "No current context set" } }

    if $namespace == null {
        _kctx-report $current
        return
    }

    let result = (do { ^kubectl config set-context --current --namespace $namespace } | complete)
    if $result.exit_code != 0 { error make { msg: ($result.stderr | str trim) } }
    print $"($current) → ($namespace)"
}

export def k-ctx [
    context?: string@_kctx-complete-contexts,
    namespace?: string@k-complete-namespaces-ctx,
] {
    if (which kubectl | is-empty) { error make { msg: "kubectl is required" } }

    if $context == null {
        let current = (k-current)
        if ($current | is-empty) {
            print "No current context set."
            return
        }
        _kctx-report $current
        return
    }

    let known = (k-contexts)
    if not ($context in $known) {
        error make { msg: $"Unknown context '($context)'. Known: ($known | str join ', ')" }
    }

    let result = (do { ^kubectl config use-context $context } | complete)
    if $result.exit_code != 0 { error make { msg: ($result.stderr | str trim) } }

    if $namespace != null {
        let ns_result = (do { ^kubectl config set-context $context --namespace $namespace } | complete)
        if $ns_result.exit_code != 0 { error make { msg: ($ns_result.stderr | str trim) } }
        print $"($context) / ($namespace)"
        return
    }

    _kctx-report $context
}
