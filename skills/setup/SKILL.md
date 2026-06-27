---
name: setup
description: Set up a git repository so planning and agent-helper files (e.g. .planning/, AGENTS/CLAUDE notes, design docs) stay tracked locally with full history but are kept OFF the public remote. Use this when the user wants a "clean remote", to "keep files local but not push them", to "scrub before publishing", to establish the clean-remote / local-overlay workflow, or asks to configure private-files-local-public-remote-clean. Stamps the repo: records config, creates REMOTE_EXCLUDE.md, installs a pre-push guard, and sets worktree.baseRef=head.
version: 0.1.0
---

# clean-remote: setup

Stamp the current repository for the **clean-remote** workflow — track everything you
want locally (with history), publish a clean public remote.

## The model (read once)
- **One private working branch** (your current branch by default) carries the local-only
  files — planning, agent helpers — committed with full history. It is never pushed.
- **`REMOTE_EXCLUDE.md`** (created here) lists those paths, and **lists itself**, so the
  policy is tracked locally but never published.
- **Publishing** (the `publish` skill) builds one clean commit on top of the remote tip,
  carrying only the new work since the last publish with those paths stripped — so the
  remote stays clean and its history stays linear.
- A **git `pre-push` hook** makes the exclusion enforced, not habitual: it blocks any
  push to the public remote whose tree still contains a private path.
- **`worktree.baseRef=head`** (project-local Claude setting) makes new worktrees branch
  from your real local line, not the stale remote.

## Two lists, never overlapping (the rule for deciding where a path goes)
Every path belongs to exactly **one** list:
- **`REMOTE_EXCLUDE.md`** → files you want tracked locally **with history** but kept off the
  remote: planning notes, agent-helper/instruction files, design drafts, intermediary
  artifacts you want to version while iterating.
- **`.gitignore`** → pure scratch/artifacts that need **no history at all**: `build/`,
  `.claude/worktrees/`, caches, logs, machine-local config (`.claude/settings.local.json` is
  already gitignored by default).

Never put the same path in both. A gitignored path is never committed, so `publish` has no
local history to strip and listing it in `REMOTE_EXCLUDE.md` silently does nothing — you also
lose the very history that was the point. When an agent adds an intermediary/agent-helper path,
it picks the list by this test: *do I want this versioned locally?* yes → `REMOTE_EXCLUDE.md`,
no → `.gitignore`. The `doctor` skill flags any path that ends up in both.

## When to use
The user wants private-but-tracked files kept out of a public remote, or asks to set up /
configure this workflow on a repo. (For *where* a given path goes — `REMOTE_EXCLUDE.md` vs
`.gitignore` — see "Two lists, never overlapping" above.)

## Do it
This is idempotent and only touches local plumbing (config, a hook, a settings file, and
`REMOTE_EXCLUDE.md`). Briefly confirm the repo + private branch with the user if ambiguous,
then run:

```bash
sh "${CLAUDE_PLUGIN_ROOT}/scripts/setup.sh"
```

Override with env if needed: `CR_SOURCE=<private-branch>`, `CR_PUBLISH=<remote-branch>`,
`CR_REMOTE=<remote>`.

After it runs: tell the user to **edit `REMOTE_EXCLUDE.md`** to list the paths they want
kept local (it ships with sensible defaults), **commit it on the private branch**, then use
the `publish` skill. Confirm the result with the `doctor` skill if they want a check.

> Precondition for a clean publish: the private branch must **share history** with the
> remote's public branch (it normally does — it descends from it). `doctor` verifies this.
> If the repo's working branch has already diverged from the remote with no common
> ancestor, say so — setup won't rewrite history; that's a manual reconcile.
