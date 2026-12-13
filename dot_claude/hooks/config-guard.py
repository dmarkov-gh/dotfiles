#!/usr/bin/env python3
"""ConfigChange: refuse user/local settings edits made mid-session; log project ones.
The source of truth for user settings is the dotfiles repo, applied outside sessions."""

import datetime
import json
import os
import sys

BLOCKED = {"user_settings", "local_settings"}


def main():
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        return 0
    source = payload.get("source", "")
    path = payload.get("file_path", "")
    log = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "config-changes.log")
    try:
        with open(log, "a") as fh:
            fh.write(f"{datetime.datetime.now().isoformat(timespec='seconds')} {source} {path} cwd={payload.get('cwd', '')}\n")
    except OSError:
        pass
    if source in BLOCKED:
        json.dump({"decision": "block", "reason": f"{source} is managed by the dotfiles repo"}, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
