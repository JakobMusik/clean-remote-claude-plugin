#!/bin/sh
# clean-remote setup — stamp this repo for the local-overlay / clean-remote workflow.
# Idempotent: safe to re-run. Records config, creates REMOTE_EXCLUDE.md (self-listed),
# installs the pre-push guard, and sets worktree.baseRef=head in project-local settings.
#
# Overridable via env: CR_REMOTE (default origin), CR_SOURCE (default current branch),
# CR_PUBLISH (default = the remote's HEAD branch, else main).
set -u
. "$(dirname "$0")/lib.sh"
cr_in_repo
root="$(git rev-parse --show-toplevel)"
cd "$root" || cr_die "could not cd to repo root"

remote="${CR_REMOTE:-origin}"
src="${CR_SOURCE:-$(git rev-parse --abbrev-ref HEAD)}"
[ "$src" != "HEAD" ] || cr_die "detached HEAD — check out your working branch before setup"

pub="${CR_PUBLISH:-}"
if [ -z "$pub" ]; then
  pub="$(git symbolic-ref --quiet --short "refs/remotes/$remote/HEAD" 2>/dev/null | sed "s#^$remote/##")"
fi
[ -n "$pub" ] || pub=main

git config clean-remote.remote "$remote"
git config clean-remote.source "$src"
git config clean-remote.publishBranch "$pub"

# REMOTE_EXCLUDE.md — the single policy file (lists itself), created only if absent.
created_excl=no
if [ ! -f REMOTE_EXCLUDE.md ]; then
  cat > REMOTE_EXCLUDE.md <<'EOF'
# REMOTE_EXCLUDE — paths kept LOCAL, stripped from the public remote by the `publish` skill.
# One git pathspec per line (repo-relative). '#' comments and blank lines are ignored.
# This file lists ITSELF, so the policy is tracked locally (with history) but never published.
#
# Add the planning / agent-helper paths you want kept off the remote. Junk that needs no
# history belongs in .gitignore instead.
#
# ONE path, ONE list: do NOT also put these paths in .gitignore. A gitignored path is never
# committed, so it has no local history for `publish` to strip — the two lists are mutually
# exclusive. (Tracked-locally-but-off-remote -> here; pure scratch/artifacts -> .gitignore.)
# `doctor` flags any path that ends up in both.
#
# Note: .claude/settings.local.json is intentionally NOT listed here — it's machine-local
# config (Claude Code gitignores it by default), so it belongs to the .gitignore world.
# baseRef=head lives there; re-run `setup` after a fresh clone to recreate it.
REMOTE_EXCLUDE.md
.planning/
EOF
  created_excl=yes
fi

# pre-push guard — installed into the shared hooks dir (covers all worktrees).
hookdir="$(git rev-parse --git-path hooks)"
mkdir -p "$hookdir"
cp "$(dirname "$0")/pre-push" "$hookdir/pre-push"
chmod +x "$hookdir/pre-push"

# .claude/settings.local.json — merge ONLY worktree.baseRef=head (preserve other keys).
python3 - "$root" <<'PY' || cr_die "could not update .claude/settings.local.json"
import json, os, sys
root = sys.argv[1]
d = os.path.join(root, ".claude")
p = os.path.join(d, "settings.local.json")
os.makedirs(d, exist_ok=True)
cfg = {}
if os.path.exists(p):
    try:
        with open(p) as f:
            cfg = json.load(f)
        if not isinstance(cfg, dict):
            cfg = {}
    except json.JSONDecodeError:
        sys.exit("settings.local.json is not valid JSON")
wt = cfg.get("worktree")
if not isinstance(wt, dict):
    wt = {}
wt["baseRef"] = "head"
cfg["worktree"] = wt
with open(p, "w") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")
PY

printf 'clean-remote: setup complete.\n'
printf '  source (private) branch     : %s\n' "$src"
printf '  public remote/branch        : %s/%s\n' "$remote" "$pub"
if [ "$created_excl" = yes ]; then
  printf '  REMOTE_EXCLUDE.md           : created — edit it to add your private paths\n'
else
  printf '  REMOTE_EXCLUDE.md           : kept existing\n'
fi
printf '  pre-push hook               : installed (%s/pre-push)\n' "$hookdir"
printf '  .claude/settings.local.json : worktree.baseRef=head\n'
printf 'Next: commit REMOTE_EXCLUDE.md on "%s", then run the publish skill to push a clean commit.\n' "$src"
