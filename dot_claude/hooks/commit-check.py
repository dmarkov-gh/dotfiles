#!/usr/bin/env python3
"""PreToolUse gate on Bash: reject git commits that break the CLAUDE.md commit rules."""

import json
import os
import re
import shlex
import sys

MAX_SUBJECT = 72
OPERATORS = {"&&", "||", ";", "|", "&", "(", ")", ";;", "|&"}
BYPASS = re.compile(r"core\.hooksPath|\bHUSKY=0\b")
TRAILER = re.compile(r"co-authored-by|generated with", re.I)
GIT_GLOBAL_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}


def segments(command):
    lexer = shlex.shlex(command, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    current = []
    for tok in lexer:
        if tok in OPERATORS:
            if current:
                yield current
            current = []
        else:
            current.append(tok)
    if current:
        yield current


def commit_args(tokens):
    for i, tok in enumerate(tokens):
        if os.path.basename(tok) != "git":
            continue
        j = i + 1
        while j < len(tokens) and tokens[j].startswith("-"):
            j += 2 if tokens[j] in GIT_GLOBAL_WITH_VALUE else 1
        if j < len(tokens) and tokens[j] == "commit":
            return tokens[j + 1:]
    return None


def parse(args):
    messages, problems = [], []
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        if tok in ("-m", "--message"):
            if i + 1 < len(args):
                messages.append(args[i + 1])
            i += 2
            continue
        if tok.startswith("--message="):
            messages.append(tok.split("=", 1)[1])
        elif tok == "--no-verify":
            problems.append("--no-verify skips the commit hooks")
        elif tok in ("-F", "--file") or tok.startswith("--file=") or tok == "--template":
            problems.append("message from a file cannot be checked; pass the subject with one -m")
        elif tok.startswith("--trailer"):
            problems.append("trailers are not allowed")
        elif tok.startswith("-") and not tok.startswith("--"):
            for k, letter in enumerate(tok[1:], start=1):
                if letter == "n":
                    problems.append("-n skips the commit hooks")
                elif letter == "m":
                    rest = tok[k + 1:]
                    if rest:
                        messages.append(rest)
                    elif i + 1 < len(args):
                        messages.append(args[i + 1])
                        i += 1
                    break
                elif letter == "F":
                    problems.append("message from a file cannot be checked; pass the subject with one -m")
                    break
                elif letter in "cCt":
                    break
        i += 1

    if len(messages) > 1:
        problems.append("several -m flags make a body; use a single subject line")
    for msg in messages:
        if "$(" in msg or "`" in msg:
            problems.append("command substitution in the message; pass the subject as a plain string")
            continue
        if "\n" in msg.strip():
            problems.append("message has more than one line; subject only, no body")
        subject = msg.strip().splitlines()[0] if msg.strip() else ""
        if TRAILER.search(msg):
            problems.append("attribution trailers are not allowed")
        if len(subject) > MAX_SUBJECT:
            problems.append(f"subject is {len(subject)} chars (limit {MAX_SUBJECT}, aim for ~60)")
        if subject.endswith("."):
            problems.append("subject ends with a period")
    return problems


def check(command):
    problems = []
    for tokens in segments(command):
        args = commit_args(tokens)
        if args is None:
            continue
        if BYPASS.search(command):
            problems.append("hook bypass (core.hooksPath / HUSKY=0)")
        problems.extend(parse(args))
    return list(dict.fromkeys(problems))


def main():
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        return 0
    if payload.get("tool_name") != "Bash":
        return 0
    command = (payload.get("tool_input") or {}).get("command") or ""
    if "commit" not in command:
        return 0
    try:
        problems = check(command)
    except ValueError:
        return 0
    if not problems:
        return 0

    reason = "Commit rules (CLAUDE.md) violated:\n" + "\n".join(
        f"  - {p}" for p in problems
    ) + (
        "\n\nRetry with one short imperative subject passed as a single -m, no body,"
        " no trailers. Never route around the hooks; if they fail, stop and report."
    )
    json.dump(
        {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": reason,
            }
        },
        sys.stdout,
    )
    return 0


if __name__ == "__main__":
    # Fail open: a crash here must not block every Bash call.
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"commit-check failed: {exc!r}", file=sys.stderr)
        sys.exit(1)
