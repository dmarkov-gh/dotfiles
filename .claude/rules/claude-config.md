---
paths:
  - "dot_claude/**"
  - "dot_claude-work/**"
  - ".chezmoitemplates/claude-settings.json"
  - "etc/claude-managed-settings.json"
---

# `dot_claude` (Claude Code config)

`~/.claude` is a live working directory — Claude Code writes sessions, caches and
plugin state into it. `dot_claude/.chezmoiignore` is therefore a **whitelist**
(`.claude/*` then `!` per managed path): a blocklist goes stale every release, as
each upgrade adds runtime directories. Its paths resolve against `$HOME`, not
against `dot_claude/` — write `.claude/agents`, never `agents`.

Adding a config file means adding its `!` line, or chezmoi ignores it. New config
surfaces Claude Code supports but this machine has yet to use: `rules/`,
`routines/`, `output-styles/`, `keybindings.json`.

`settings.local.json` stays unmanaged. No skills are managed yet: whitelist one
as `.claude/skills/*` plus `!.claude/skills/<name>`, since `skills/` also holds
the cloud-`synced/` tree, and give `dot_claude-work` a `symlink_<name>.tmpl`
and `!` line too. `agents/` is unmanaged; `~/.claude-work/agents` only links to it.

`hooks/` holds `prose-check.py` (PreToolUse on Edit/Write/NotebookEdit),
`commit-check.py` (PreToolUse on Bash, enforces the commit-message rules) and
`config-guard.py` (ConfigChange), which keeps a running session from picking up edits
to user or local settings — after `make apply` restart the session — and logs
every settings change to `config-changes.log` in the config dir.

`~/.claude-work` is a second profile for the work subscription, picked by the
`claude` wrapper in `agent-cua.nu.tmpl` (`claudeWorkDirs`, or
`--account-work`/`--account-personal`). It symlinks `CLAUDE.md`, `agents`
and `hooks` back to `~/.claude`, except `settings.json`: both profiles render
`.chezmoitemplates/claude-settings.json`, since a symlink would not survive
Claude Code rewriting the file. The one-liner passes `claudeProfile`. Neither
profile's sandbox `allowWrite` includes `claudeWorkDirs`: a session writes only
its cwd and build caches, never sibling repos.

`claude-settings.json` carries a hand-written `autoMode` block. Left to itself
Claude Code regenerates that key from whatever repo it last ran in, writing the
employer's hosts and that project's secret paths into a public repo — so the
tracked block is machine-wide and pulls every private identifier from
`gitlabHost`/`goPrivate`/`dockerPhpRepo`. Rewrite it by hand rather than
re-adding a profiled one; `make drift` catches the overwrite.
