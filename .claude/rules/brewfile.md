---
paths:
  - "Brewfile.tmpl"
  - "dot_config/nushell/autoload/empty_docker-php.nu.tmpl"
---

# Brewfile

Entries: grouped by kind, then `## Category: <Name>`, alphabetized, one-line
description each. `# why:` above an entry when the choice isn't self-evident.

**`workGoTools` is only for tools that install unattended.** `brew bundle` treats
a failed `go install` as a bundle failure, so one tool needing a VPN or a
credential makes every `make update` end red.

# No host PHP

The project's container is the PHP version of record: don't re-add `php`,
`composer`, `pecl` or `shivammathur/*` taps to `Brewfile.tmpl`, or a host branch
to `empty_docker-php.nu.tmpl`.
