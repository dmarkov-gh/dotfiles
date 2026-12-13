# An orphaned shell spins the REPL at 100% CPU: atuin's pre_prompt hook panics on
# every prompt. Prepend: anything after that hook never runs.
$env.config.hooks.pre_prompt = (
  $env.config.hooks.pre_prompt?
  | default []
  | where { |h| not (($h | describe | str starts-with "record") and ($h.name? == "orphan-guard")) }
  | prepend {
    name: "orphan-guard"
    code: { ||
      if not (is-terminal --stdin) or ((^ps -o ppid= -p $nu.pid | str trim) == "1") { exit }
    }
  }
)
