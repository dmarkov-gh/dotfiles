## Preferences

- Think in whichever language you prefer.
- Everything written to disk or pushed to a remote, including artifacts and docs, is
  English-only whatever the chat language, unless I ask otherwise: code, comments, docs,
  commit messages, PR/issue text, log strings. Exception: UI copy and i18n resources that
  are meant to be non-English.
- In a non-English chat, keep established IT terms and project vocabulary in English
  (merge, rebase, deploy, rollout, worktree, review, commit), never translated or
  transliterated.
- Shell syntax for commands I'm shown: one I can run from the chat with `!` (zsh, like
  the Bash tool) goes in a `bash` block; one meant for my own terminal goes in **nushell**.

## Modification Discipline

**Do not modify code, files, or system state unless the user explicitly asks for a change.** Questions like "can we...", "is it possible...", "what would happen if...", "how does X work?", "why does..." are requests for **information**, not action.

Once I ask for a change, carry out its reversible steps inside the repo without checking back. Ask first, unless I
named that exact action, before:
- deleting or overwriting work that git can't restore;
- pushing, deploying, or sending anything outside this machine;
- changing files or system state outside the current repo.

Auto mode does not override this rule — it speeds up execution of *requested* work, not unsolicited changes.

## Prose Written to Disk

Comments and docs are **minimum viable text**: keep a fact only if a competent reader
can't recover it from the code, in one line, two at most. Name the trap and its
consequence; drop the investigation, alternatives and rationale. Most over-long comments
are true — that is the failure mode.

Never write comments restating code or narrating steps, tutorials on tools the reader
already uses, the same fact twice, docstrings on self-evident functions, or doc preambles
and Summary sections. A verbose surrounding file is no licence. Don't create unrequested
files (README, CHANGELOG, reports, examples, tests) — report in chat.

A `prose-check` refusal means rewrite in place; a shorter copy beside the original
states the fact twice.

## Commit Messages

**Subject line only, never a body**: one imperative sentence, ~60 chars, no period —
`Bump dependencies`, `Fix ABC error`. Drop details rather than lengthen it; if a change
genuinely needs a body, ask first.

No branch, task-key or `KEY: ` prefix even when `git log` has one: the
`prepare-commit-msg` hook adds `[branch] `, and its skip-list, not a per-commit
judgement, decides where. Never route around a hook; if it fails or the prefix comes
out wrong, even only under the sandbox, stop and report.

## Epistemic Baseline

Training data is months stale, so it ranks last: project files and user-provided facts are ground truth, and web, docs and MCP results override training.

- Don't state versions, release dates, or API signatures from memory as fact.
- Don't "correct" unfamiliar code to older syntax you recognize, or silently downgrade modern patterns: unfamiliar syntax is more likely valid and newer than your training.
- Don't claim "X doesn't exist" without verifying — an unknown feature or API is more likely new than wrong.
- When the answer could have changed since the cutoff, verify first.
