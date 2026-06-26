#!/bin/sh
# clean-remote doctor — report whether the workflow is correctly set up and safe to publish.
set -u
. "$(dirname "$0")/lib.sh"
cr_in_repo

remote="$(cr_remote)"; pub="$(cr_publish_branch)"; src="$(cr_source)"
OK="[ ok ]"; BAD="[FAIL]"; WARN="[warn]"

printf 'clean-remote: doctor\n'
printf '  config : source=%s  remote=%s  publishBranch=%s\n' "$src" "$remote" "$pub"

# pre-push hook
hookdir="$(git rev-parse --git-path hooks)"
if [ -x "$hookdir/pre-push" ] && grep -q "clean-remote" "$hookdir/pre-push" 2>/dev/null; then
  printf '  %s pre-push guard installed\n' "$OK"
else
  printf '  %s pre-push guard missing — run the setup skill\n' "$BAD"
fi

# settings.local.json
baseref="$(python3 -c 'import json,sys
try: print(json.load(open(".claude/settings.local.json")).get("worktree",{}).get("baseRef",""))
except Exception: print("")' 2>/dev/null)"
if [ "$baseref" = head ]; then
  printf '  %s worktree.baseRef=head\n' "$OK"
else
  printf '  %s worktree.baseRef not "head" (got: %s)\n' "$WARN" "${baseref:-unset}"
fi

# REMOTE_EXCLUDE present + self-listed
excl="$(cr_exclude_paths "$src")"
if [ -n "$excl" ]; then
  if printf '%s\n' "$excl" | grep -qx "REMOTE_EXCLUDE.md"; then
    printf '  %s REMOTE_EXCLUDE.md lists itself\n' "$OK"
  else
    printf '  %s REMOTE_EXCLUDE.md does not list itself (it would leak to the remote)\n' "$WARN"
  fi
  printf '  private paths : %s\n' "$(printf '%s' "$excl" | tr '\n' ' ')"

  # Overlap check — a path in BOTH REMOTE_EXCLUDE.md and .gitignore is contradictory:
  # gitignored paths are never committed, so they carry no local history for `publish`
  # to strip. Each path belongs in exactly ONE list.
  overlap="$(printf '%s\n' "$excl" | while IFS= read -r p; do
    [ -n "$p" ] || continue
    git check-ignore --no-index -q -- "${p%/}" 2>/dev/null && printf '%s\n' "$p"
  done)"
  if [ -z "$overlap" ]; then
    printf '  %s no REMOTE_EXCLUDE path is also gitignored\n' "$OK"
  else
    printf '  %s paths in BOTH REMOTE_EXCLUDE.md and .gitignore (contradictory — gitignored\n' "$WARN"
    printf '         paths are never committed, so publish has no local history to strip):\n'
    printf '%s\n' "$overlap" | sed 's/^/        /'
    printf '         fix: keep each path in ONE list — remove from .gitignore to track it\n'
    printf '         locally, or drop it from REMOTE_EXCLUDE.md if it is just scratch.\n'
  fi
else
  printf '  %s no REMOTE_EXCLUDE.md on "%s" — nothing is marked private\n' "$WARN" "$src"
fi

# publishability + leak check against the remote tip
git fetch "$remote" "$pub" >/dev/null 2>&1 || true
base="refs/remotes/$remote/$pub"
if git rev-parse --verify --quiet "$base^{commit}" >/dev/null 2>&1; then
  if git merge-base "$base" "$src" >/dev/null 2>&1; then
    printf '  %s "%s" shares history with %s/%s (clean squash-publish)\n' "$OK" "$src" "$remote" "$pub"
  else
    printf '  %s "%s" has NO common history with %s/%s — publish would conflict\n' "$BAD" "$src" "$remote" "$pub"
  fi
  if [ -n "$excl" ]; then
    leaked="$(git ls-tree -r --name-only "$base" -- $excl 2>/dev/null)"
    if [ -z "$leaked" ]; then
      printf '  %s no private paths present on %s/%s\n' "$OK" "$remote" "$pub"
    else
      printf '  %s private paths ALREADY on %s/%s:\n' "$BAD" "$remote" "$pub"
      printf '%s\n' "$leaked" | sed 's/^/        /'
    fi
  fi
else
  printf '  %s %s/%s not found locally — fetch it or set clean-remote.publishBranch\n' "$WARN" "$remote" "$pub"
fi
