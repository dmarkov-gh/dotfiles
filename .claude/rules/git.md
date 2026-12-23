---
paths:
  - "dot_gitconfig*"
  - "dot_git-templates/**"
  - ".chezmoitemplates/gitconfig-account"
  - "private_dot_ssh/**"
---

# Git hooks

`dot_git-templates/hooks/executable_prepare-commit-msg` prepends `[branch] ` to a commit
subject, skipping `main master develop staging test` and merges. It reaches repos
via `init.templatedir`, which copies at `git init`/`clone` time only — so editing
the template leaves every existing repo on the old copy. `projects hooks` reports
divergence for the repos in `$PWD` (`-d` for deeper trees), `--fix` recopies from
the deployed `~/.git-templates`, not from this repo. Repos with `core.hooksPath`
set are reported, never overwritten: there `.git/hooks` is dead.

# Git identity and signing

Two independent axes, both `includeIf` at the bottom of `dot_gitconfig.tmpl`:
identity by **path** (`gitdir:`) and GitLab push options by **remote URL**
(`hasconfig:` → `~/.gitconfig-gitlab`). Includes must stay below `[user]`; git
takes the last value.

Identities are `[[data.gitAccounts]]` entries, one `dot_gitconfig-<name>.tmpl`
each — a one-liner calling `.chezmoitemplates/gitconfig-account` with its name. **Array order is load-bearing**: a tree
nested inside an earlier account's `dir` matches both includes and the last
wins. An entry's `signFormat` picks ssh vs openpgp signing and keeps openpgp
ones out of `allowed_signers`.

Signing is SSH-format via 1Password's `op-ssh-sign` — no key on disk, so `~/.ssh/`
is safe to commit. Two traps worth knowing before touching it: `gitSigningKey`
must be an **SSH public key**, not a GPG fingerprint (a fingerprint isn't
rejected, commits just fail later); and the forge needs the key uploaded a
**second** time as a signing key or the web UI says "Unverified".

Verify against a real `.git` — `git -c includeIf…` is ignored, includes resolve
when reading files:

```sh
git -C <repo> config user.email
GIT_TRACE_PACKET=1 git push --dry-run 2>&1 | grep 'push> merge'
git -C <repo> log --show-signature -1
```
