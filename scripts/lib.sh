# clean-remote shared helpers (POSIX sh). Source with: . "$(dirname "$0")/lib.sh"
# Config lives in git config (per-repo, local, never pushed). Two scopes:
#   - repo-wide keys under the [clean-remote] section (remote, publishBranchTemplate)
#   - per-branch keys under branch.<name>.* — git's own idiom, alongside
#     branch.<name>.remote / branch.<name>.merge:
#       branch.<name>.cleanRemotePublish    public branch this dev branch publishes to
#       branch.<name>.cleanRemoteSyncpoint  last commit `sync` integrated for this branch
#
# Per-branch model: EACH local dev branch maps to its OWN public squashed branch. There is
# no single global "source" anymore — commands act on the current branch (or an explicit one).

cr_die() { printf 'clean-remote: %s\n' "$*" >&2; exit 1; }

cr_in_repo() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || cr_die "not inside a git repository"
}

cr_remote() { git config clean-remote.remote 2>/dev/null || echo origin; }

# The local dev branch a command operates on: explicit $1 if non-empty, else current HEAD.
# Errors on a detached HEAD — you must name (or be on) the branch you want to publish.
cr_target_branch() {  # $1 = optional explicit branch name
  if [ -n "${1:-}" ]; then
    printf '%s\n' "$1"
    return
  fi
  b=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
  [ -n "$b" ] && [ "$b" != "HEAD" ] \
    || cr_die "detached HEAD — check out the dev branch you want, or pass --branch <name>"
  printf '%s\n' "$b"
}

# Template mapping a local branch name to its public branch name. '%s' = same name (default).
cr_publish_template() {
  t=$(git config clean-remote.publishBranchTemplate 2>/dev/null) \
    && [ -n "$t" ] && { printf '%s\n' "$t"; return; }
  printf '%s\n' '%s'
}

# The public branch for local branch $1: per-branch override wins, else the template applied.
# The branch name is passed as a printf ARGUMENT (not the format), so '%' in a branch name is
# safe; the template is the format and is expected to contain exactly one '%s'.
cr_publish_branch_for() {  # $1 = local branch
  o=$(git config "branch.$1.cleanRemotePublish" 2>/dev/null) \
    && [ -n "$o" ] && { printf '%s\n' "$o"; return; }
  # shellcheck disable=SC2059
  printf "$(cr_publish_template)\n" "$1"
}

# Per-branch syncpoint (replaces the old global clean-remote.syncpoint). `sync` writes it;
# `publish` reads it (honoured only while it's an ancestor of the branch).
cr_syncpoint_for() {  # $1 = local branch
  git config "branch.$1.cleanRemoteSyncpoint" 2>/dev/null || true
}

# Reverse map: given a PUBLIC branch name, print the local dev branch that publishes to it
# (the first local head whose cr_publish_branch_for matches). Used by the pre-push guard to
# pick the right private-path list for an outgoing ref. Empty if none maps.
# (Git ref names cannot contain spaces, so word-splitting the head list is safe.)
cr_devbranch_for_public() {  # $1 = public branch name
  for b in $(git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null); do
    [ "$(cr_publish_branch_for "$b")" = "$1" ] && { printf '%s\n' "$b"; return; }
  done
}

cr_exclude_file() { echo "REMOTE_EXCLUDE.md"; }

# Print the excluded pathspecs (one per line) read from <ref>'s REMOTE_EXCLUDE.md.
# '#' comments and blank lines are ignored. <ref> is a branch or commit.
cr_exclude_paths() {  # $1 = ref
  git show "$1:$(cr_exclude_file)" 2>/dev/null \
    | sed 's/#.*//' \
    | sed 's/[[:space:]]*$//' \
    | grep -v '^[[:space:]]*$' || true
}

# The commit-message trailer that records which private source commit a published
# commit was built from. `publish` writes it; the next publish reads it back to know
# where to diff from. (Mirrors the `(cherry picked from commit <sha>)` convention.)
cr_trailer_key() { echo "clean-remote-source"; }

# Print the source SHA recorded by the most recent publish reachable from <ref>, or
# nothing if none carries the trailer. Walking from the tip means an external commit
# made directly on the public branch (which has no trailer) is skipped over to the
# last real publish underneath it — so the incremental delta is computed correctly
# even when the public branch advanced on its own.
cr_last_published() {  # $1 = ref (e.g. the remote tip)
  git log "$1" --format="%(trailers:key=$(cr_trailer_key),valueonly)" 2>/dev/null \
    | awk 'NF{gsub(/[[:space:]]/,""); if($0!=""){print; exit}}'
}

# Print the EXTERNAL commits on <base> that aren't yet in <src> — i.e. work pushed
# directly to the public branch (e.g. a merged contributor PR) that the private branch
# hasn't integrated. Oldest first, so the list can be cherry-picked in order.
#
# Two filters make this exact and idempotent:
#   - patch-id (`git cherry`): a commit already present in <src> (e.g. one a previous
#     sync cherry-picked) is marked '-' and skipped — so re-running never re-integrates.
#   - trailer: our own publish commits carry `clean-remote-source`; their content came
#     FROM <src>, so they're not external work and are skipped.
cr_external_commits() {  # $1 = base ref, $2 = source ref
  git cherry "$2" "$1" 2>/dev/null | while read -r sign sha; do
    [ "$sign" = "+" ] || continue
    t="$(git show -s --format="%(trailers:key=$(cr_trailer_key),valueonly)" "$sha" 2>/dev/null \
         | tr -d '[:space:]')"
    [ -n "$t" ] && continue
    printf '%s\n' "$sha"
  done
}
