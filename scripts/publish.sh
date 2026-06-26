#!/bin/sh
# clean-remote publish — build ONE clean commit on top of the public remote's tip,
# with REMOTE_EXCLUDE paths stripped, ready to push.
#
# It NEVER pushes and NEVER touches your working tree: it works in an ephemeral
# worktree based on the remote tip, leaves a branch holding the clean commit, and
# prints the exact review / push / cleanup commands. You push when you're ready.
#
# Usage: publish.sh ["commit message"]
set -u
. "$(dirname "$0")/lib.sh"
cr_in_repo

remote="$(cr_remote)"
pub="$(cr_publish_branch)"
src="$(cr_source)"
msg="${1:-}"

git rev-parse --verify --quiet "refs/heads/$src" >/dev/null 2>&1 \
  || cr_die "source branch '$src' not found — run the setup skill first"

# Refresh the remote tip we publish onto.
git fetch "$remote" "$pub" >/dev/null 2>&1 || git fetch "$remote" >/dev/null 2>&1 || true
base="refs/remotes/$remote/$pub"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null 2>&1 \
  || cr_die "remote base '$remote/$pub' not found — push an initial commit there, or set clean-remote.publishBranch"

excl="$(cr_exclude_paths "$src")"

tmp="$(mktemp -d)"
br="clean-remote/publish-$$"
made_branch=0   # set once we own the worktree+branch, so cleanup never nukes a pre-existing branch
keep_branch=0   # set on success: keep the publish branch (it holds the clean commit)

# Cleanup runs on ANY exit — normal, cr_die, or an interrupt (Ctrl-C / SIGTERM / SIGHUP) —
# so a killed or failed run never leaves a dangling worktree, branch, or temp dir behind.
# The temp worktree lives outside the repo (mktemp), so it can't pollute status or leak.
cleanup() {
  git worktree remove --force "$tmp" >/dev/null 2>&1 || true
  rm -rf "$tmp" >/dev/null 2>&1 || true        # covers the case where the worktree was never added
  git worktree prune >/dev/null 2>&1 || true   # drop any dangling worktree admin entry
  [ "$made_branch" = 1 ] && [ "$keep_branch" = 0 ] && git branch -D "$br" >/dev/null 2>&1
  true
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

git worktree add -q -b "$br" "$tmp" "$base" 2>/dev/null \
  || cr_die "could not create the publish worktree (does branch '$br' already exist?)"
made_branch=1

# Stage all of the source branch's net work onto the remote-tip base.
if ! git -C "$tmp" merge --squash "$src" >/dev/null 2>&1; then
  if git -C "$tmp" ls-files -u | grep -q .; then
    cr_die "merge conflict squashing '$src' onto $remote/$pub — the public branch diverged; reconcile manually"
  fi
fi

# Strip the private paths from the index AND the worktree (so the commit is clean).
if [ -n "$excl" ]; then
  printf '%s\n' "$excl" | while IFS= read -r p; do
    [ -n "$p" ] && git -C "$tmp" rm -rf -q --ignore-unmatch -- "$p" >/dev/null 2>&1
    true
  done
fi

[ -n "$msg" ] || msg="Publish update from $src"
if ! git -C "$tmp" commit -q -m "$msg" >/dev/null 2>&1; then
  # keep_branch stays 0 → the EXIT trap removes the worktree and deletes the empty branch.
  printf 'clean-remote: nothing to publish — "%s" is already in sync with %s/%s.\n' "$src" "$remote" "$pub"
  exit 0
fi

newsha="$(git -C "$tmp" rev-parse --short HEAD)"
keep_branch=1   # success → the EXIT trap removes only the worktree; branch '$br' survives, holding the clean commit

printf 'clean-remote: built clean commit %s on branch "%s" (based on %s/%s).\n' "$newsha" "$br" "$remote" "$pub"
printf '  review : git show %s   |   git diff %s/%s..%s\n' "$br" "$remote" "$pub" "$br"
printf '  push   : git push %s %s:%s\n' "$remote" "$br" "$pub"
printf '  tidy   : git branch -D %s\n' "$br"
