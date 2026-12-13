# Notify when a slow command finishes; cmux itself holds the banner back for a
# focused pane.

const THRESHOLD_MS = 30_000

# Interactive or long by nature — notifying on these is pure noise.
const IGNORED = ["nu" "claude" "yazi" "k9s" "lazygit" "btop" "ssh" "fzf" "bat" "less" "nano" "zed" "sudo"]

# pre_execution records the line; pre_prompt consumes it, so a bare Enter
# (which keeps the old CMD_DURATION_MS) has nothing left to report.
$env.config.hooks.pre_execution = (
  $env.config.hooks.pre_execution?
  | default []
  | where { |h| not (($h | describe | str starts-with "record") and ($h.name? == "slow-command-record")) }
  | append {
    name: "slow-command-record"
    code: { || $env.SLOW_CMD = (commandline | str trim) }
  }
)

$env.config.hooks.pre_prompt = (
  $env.config.hooks.pre_prompt?
  | default []
  | where { |h| not (($h | describe | str starts-with "record") and ($h.name? == "slow-command-notify")) }
  | append {
    name: "slow-command-notify"
    code: { ||
      let cmd = ($env.SLOW_CMD? | default "")
      if ($cmd | is-empty) { return }
      hide-env SLOW_CMD

      if not ("CMUX_SURFACE_ID" in $env) { return }
      let ms = ($env.CMD_DURATION_MS? | default "0" | into int)
      if $ms < $THRESHOLD_MS { return }

      let head = ($cmd | split row --regex '\s+' | first | default "")
      if ($head in $IGNORED) { return }

      let status = (if ($env.LAST_EXIT_CODE? | default 0) == 0 { "✓" } else { "✗" })
      let body = ($cmd | split chars | first 120 | str join)
      do -i { ^cmux notify --title $"($status) (($ms * 1ms))" --body $body } | complete | ignore
    }
  }
)
