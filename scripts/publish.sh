#!/bin/sh
# clean-remote publish — build ONE clean commit on top of the public remote's tip,
# carrying ONLY the new work since the last publish, with REMOTE_EXCLUDE paths stripped,
# ready to push.
#
# Why incremental, not `merge --squash`:
#   The published commit is deliberately NOT a descendant of the private branch (recording
#   it as a parent would leak private history and files). So the private and public branches
#   permanently fork at their first shared commit. A plain `git merge`/`merge --squash`
#   therefore re-merges against that frozen fork point on every publish and conflicts the
#   moment an already-published file changes again — its public version looks like a rival
#   concurrent edit. Instead we forward-port only the delta since the LAST published source
#   commit. We recorded that commit as a `clean-remote-source:` trailer on the public commit,
#   so the delta's non-excluded paths already match the current public tip and apply straight
#   onto it: the base advances correctly, and commits made directly on the public branch
#   (e.g. a merged community PR) survive untouched.
#
# It NEVER pushes and NEVER touches your working tree: it works in an ephemeral worktree
# based on the remote tip, leaves a branch holding the clean commit, and prints the exact
# review / push / cleanup commands. You push when you're ready.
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
srcsha="$(git rev-parse "refs/heads/$src")"

# Refresh the remote tip we publish onto.
git fetch "$remote" "$pub" >/dev/null 2>&1 || git fetch "$remote" >/dev/null 2>&1 || true
base="refs/remotes/$remote/$pub"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null 2>&1 \
  || cr_die "remote base '$remote/$pub' not found — push an initial commit there, or set clean-remote.publishBranch"

# Choose the point we diff the source FROM. It must be a private commit whose non-excluded
# tree matches the current public tip, so the delta `from..src` is a clean forward patch.
# Two candidates can play that role; we take whichever is FURTHER along the source branch:
#   - the trailer point: the source commit recorded by the last publish (read off the public
#     branch — self-healing across unpushed builds, fresh clones, and external commits).
#   - the syncpoint: the commit the `sync` skill produced when it cherry-picked external
#     public work (e.g. a merged PR) back into the source. After a sync this is newer than
#     the trailer point, and skipping to it is what stops an edit to a synced file from
#     3-way-merging against a stale base (a spurious "public diverged" conflict).
# Each candidate counts only if it's an ANCESTOR of the current source — that quietly
# discards a stale syncpoint (sync built but never applied, or history rewound) and a
# trailer point left behind by a private-history rewrite, with no extra bookkeeping.
#
# Fallback (first publish ever, or neither candidate is valid): diff from the public tip
# itself, resyncing "<source> minus excludes" onto it in one clean, conflict-free step. We
# must NOT fall back to the fork point / merge-base: the published commit is not in the
# source's ancestry, so diffing from the frozen fork point resurrects the very conflict this
# design avoids. The fallback can't tell external-only public changes from stale source
# content, so it behaves like a snapshot; the next publish is incremental again.
from=""
lp="$(cr_last_published "$base")"
if [ -n "$lp" ] && git rev-parse --verify --quiet "$lp^{commit}" >/dev/null 2>&1 \
   && git merge-base --is-ancestor "$lp" "$srcsha" 2>/dev/null; then
  from="$lp"
fi
sp="$(git config clean-remote.syncpoint 2>/dev/null || true)"
if [ -n "$sp" ] && git rev-parse --verify --quiet "$sp^{commit}" >/dev/null 2>&1 \
   && git merge-base --is-ancestor "$sp" "$srcsha" 2>/dev/null; then
  # prefer the syncpoint only when it is at/after the trailer point on the source branch
  if [ -z "$from" ] || git merge-base --is-ancestor "$from" "$sp" 2>/dev/null; then
    from="$sp"
  fi
fi
[ -n "$from" ] || from="$base"

excl="$(cr_exclude_paths "$src")"

# Build the REMOTE_EXCLUDE pathspecs into the positional params, so the delta never
# contains a private path in the first place. ($1 was already captured into $msg above.)
set --
if [ -n "$excl" ]; then
  oldifs="$IFS"
  IFS='
'
  for p in $excl; do
    [ -n "$p" ] && set -- "$@" ":(exclude)$p"
  done
  IFS="$oldifs"
fi

patch=""
tmp=""
br="clean-remote/publish-$$"
made_branch=0   # set once we own the worktree+branch, so cleanup never nukes a pre-existing branch
keep_branch=0   # set on success: keep the publish branch (it holds the clean commit)

# Cleanup runs on ANY exit — normal, cr_die, or an interrupt (Ctrl-C / SIGTERM / SIGHUP) —
# so a killed or failed run never leaves a dangling worktree, branch, or temp file behind.
# The temp worktree/patch live outside the repo (mktemp), so they can't pollute status.
cleanup() {
  [ -n "$patch" ] && rm -f "$patch" >/dev/null 2>&1
  if [ -n "$tmp" ]; then
    git worktree remove --force "$tmp" >/dev/null 2>&1 || true
    rm -rf "$tmp" >/dev/null 2>&1 || true        # covers the case where the worktree was never added
  fi
  git worktree prune >/dev/null 2>&1 || true     # drop any dangling worktree admin entry
  [ "$made_branch" = 1 ] && [ "$keep_branch" = 0 ] && git branch -D "$br" >/dev/null 2>&1
  true
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# The exclude-filtered delta from..src. --binary so binary changes carry their blobs;
# the index lines let `git apply --3way` find the pre/post images by OID.
patch="$(mktemp)"
git diff --binary "$from..$srcsha" -- . "$@" > "$patch" 2>/dev/null

if [ ! -s "$patch" ]; then
  printf 'clean-remote: nothing to publish — "%s" is already in sync with %s/%s.\n' "$src" "$remote" "$pub"
  exit 0
fi

tmp="$(mktemp -d)"
git worktree add -q -b "$br" "$tmp" "$base" 2>/dev/null \
  || cr_die "could not create the publish worktree (does branch '$br' already exist?)"
made_branch=1

# Forward-port the delta onto the public tip. --3way uses the recorded blob versions as the
# merge base, so a hunk an external public commit already applied is reconciled rather than
# blindly rejected; a genuine overlap (the public branch changed the same lines) leaves
# conflicts in the index, which we surface instead of forcing.
if ! git -C "$tmp" apply --index --3way --whitespace=nowarn "$patch" >/dev/null 2>&1; then
  if git -C "$tmp" ls-files -u | grep -q .; then
    cr_die "conflict applying new work onto $remote/$pub — the public branch changed the same lines; reconcile manually"
  fi
  cr_die "could not apply the update onto $remote/$pub — reconcile manually"
fi

# Defensive strip: the delta never adds excluded paths, but the public tip might already
# carry one (e.g. a pre-clean-remote leak). Remove it so the commit is clean.
if [ -n "$excl" ]; then
  printf '%s\n' "$excl" | while IFS= read -r p; do
    [ -n "$p" ] && git -C "$tmp" rm -rf -q --ignore-unmatch -- "$p" >/dev/null 2>&1
    true
  done
fi

# Net-zero after applying + stripping (e.g. the public branch already contained this work)
# → nothing public-visible to publish.
if git -C "$tmp" diff --cached --quiet; then
  printf 'clean-remote: nothing to publish — "%s" is already in sync with %s/%s.\n' "$src" "$remote" "$pub"
  exit 0
fi

[ -n "$msg" ] || msg="Publish update from $src"
# Record the exact source commit as a trailer so the NEXT publish knows where to diff from.
if ! printf '%s\n\n%s: %s\n' "$msg" "$(cr_trailer_key)" "$srcsha" \
     | git -C "$tmp" commit -q -F - >/dev/null 2>&1; then
  printf 'clean-remote: nothing to publish — "%s" is already in sync with %s/%s.\n' "$src" "$remote" "$pub"
  exit 0
fi

newsha="$(git -C "$tmp" rev-parse --short HEAD)"
keep_branch=1   # success → the EXIT trap removes only the worktree; branch '$br' survives, holding the clean commit

printf 'clean-remote: built clean commit %s on branch "%s" (based on %s/%s).\n' "$newsha" "$br" "$remote" "$pub"
printf '  review : git show %s   |   git diff %s/%s..%s\n' "$br" "$remote" "$pub" "$br"
printf '  push   : git push %s %s:%s\n' "$remote" "$br" "$pub"
printf '  tidy   : git branch -D %s\n' "$br"
