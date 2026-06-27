---
name: publish
description: Publish a clean commit to the public remote — apply the private working branch's new work onto the remote tip and strip the REMOTE_EXCLUDE (local-only) paths, leaving the planning/agent files behind. Use this when the user wants to "publish", "push a clean version", "update the remote without the private files", "release this phase", or "make a clean commit for the remote" in a repo set up with clean-remote. Never pushes on its own and never touches your working tree; it hands back the exact push command.
version: 0.1.0
---

# clean-remote: publish

Build **one clean commit** on top of the public remote's tip — carrying only the new work
since the last publish, with the local-only (`REMOTE_EXCLUDE.md`) paths stripped — ready for
you to push.

## When to use
The user wants to update the public remote from their private working branch without the
planning/agent-helper files — "publish", "release this phase", "push a clean version". The
repo must already be set up (the `setup` skill); if config is missing, run `setup` first.

## What it guarantees
- **Never pushes** — it leaves a branch holding the clean commit and prints the push command.
- **Never touches your working tree** — all work happens in an ephemeral worktree based on
  the remote tip. The clean commit's parent IS that tip, so your push fast-forwards and the
  public history stays linear.
- The commit's tree has **no `REMOTE_EXCLUDE` paths** — the pre-push guard is the backstop.

## Do it
Pick a clear commit message (read the private branch's recent commits to summarize the work,
and match the remote's existing commit style). Then:

```bash
sh "${CLAUDE_PLUGIN_ROOT}/scripts/publish.sh" "<commit message>"
```

The script prints three commands — **review**, **push**, **tidy**. Relay them to the user
and recommend they review the diff (`git diff <remote>/<branch>..<the printed branch>`)
before pushing. Do **not** run the push yourself unless the user explicitly asks.

If it reports "nothing to publish", the remote is already in sync — say so. If it reports a
conflict, the public branch changed the same lines as your new work; surface it and let the
user reconcile rather than forcing it.
