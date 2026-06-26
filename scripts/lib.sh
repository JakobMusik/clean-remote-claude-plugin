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
