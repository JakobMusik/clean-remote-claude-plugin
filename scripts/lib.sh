# clean-remote shared helpers (POSIX sh). Source with: . "$(dirname "$0")/lib.sh"
# Config lives in git config under the [clean-remote] section (per-repo, local, never pushed).

cr_die() { printf 'clean-remote: %s\n' "$*" >&2; exit 1; }

cr_in_repo() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || cr_die "not inside a git repository"
}

cr_remote() { git config clean-remote.remote 2>/dev/null || echo origin; }

# The private working branch (carries the local-only files). Falls back to current branch.
cr_source() { git config clean-remote.source 2>/dev/null || git rev-parse --abbrev-ref HEAD; }

# The public branch on the remote we publish onto (e.g. main). Falls back to the remote's default.
cr_publish_branch() {
  pb=$(git config clean-remote.publishBranch 2>/dev/null) && [ -n "$pb" ] && { echo "$pb"; return; }
  r=$(cr_remote)
  d=$(git symbolic-ref --quiet --short "refs/remotes/$r/HEAD" 2>/dev/null | sed "s#^$r/##")
  [ -n "$d" ] && { echo "$d"; return; }
  echo main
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
