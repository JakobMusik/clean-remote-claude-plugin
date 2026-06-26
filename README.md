# clean-remote

A Claude Code plugin for the **local-overlay / clean-remote** workflow: keep planning and
agent-helper files tracked locally with full history, while the public remote stays clean.

## Why
Some files you want versioned locally — planning notes, agent instructions, design drafts —
but never on a public remote. The fragile way is to remember to scrub before each push. This
plugin makes the clean remote a property of the setup, not a habit:

- a **private working branch** carries the local-only files (committed, with history);
- **`REMOTE_EXCLUDE.md`** declares those paths and lists itself;
- **`publish`** builds one squashed commit on top of the *remote tip* with those paths
  stripped — so the remote shares real history (clean `push`/`pull`, no unrelated-history
  divergence);
- a git **`pre-push` hook** blocks any push to the public remote that still contains a
  private path — so a stray `git push` can't leak.

Junk that needs no history isn't this plugin's job — that just goes in `.gitignore`. Keep the
two lists **disjoint**: tracked-but-off-remote → `REMOTE_EXCLUDE.md`, pure scratch → `.gitignore`,
never both (a gitignored path is never committed, so there's no history for `publish` to strip).
`doctor` flags any overlap.

## Installation
This is a Claude Code plugin. The repo doubles as its own single-plugin **marketplace**
(`.claude-plugin/marketplace.json`), so you can install it directly.

**From the hosted repo** (on GitHub at `JakobMusik/clean-remote-claude-plugin`):

    /plugin marketplace add JakobMusik/clean-remote-claude-plugin
    /plugin install clean-remote@jakobmusik

**From a local clone** — add the directory as a marketplace, then install:

    /plugin marketplace add /path/to/clean-remote
    /plugin install clean-remote@jakobmusik

**For development** — load the working copy without installing (use `/reload-plugins` to pick
up edits live):

    claude --plugin-dir /path/to/clean-remote

Verify with `/plugin` (Installed tab) or `/plugin list`. Skills under `skills/` are
auto-discovered — no registration needed — and appear namespaced as `clean-remote:setup`,
`clean-remote:publish`, `clean-remote:doctor`, and `clean-remote:uninstall`.

## Skills
| Skill | What it does |
|-------|--------------|
| `setup` | Stamp the repo: record config, create `REMOTE_EXCLUDE.md`, install the pre-push guard, set `worktree.baseRef=head`. Idempotent. |
| `publish` | Squash the private branch's work onto the remote tip, strip `REMOTE_EXCLUDE` paths, leave a clean commit ready to push. Never pushes; never touches your tree. |
| `doctor` | Verify the guard, settings, exclude list (incl. no `.gitignore` overlap), history relationship, and that nothing private already leaked. |
| `uninstall` | Remove the hook, the `baseRef` override, and config. Keeps your files, branches, and published commits. |

## Quick start
`setup`, `publish`, and `doctor` are **skills** — invoke them inside Claude Code (e.g. ask it
to "run clean-remote setup"). The `git` commands below run in your shell.

**1. One-time, per repo.** On your working branch, with the remote already configured, run the
**`setup`** skill. It stamps the repo (git config, pre-push hook, `worktree.baseRef=head` — see
[Configuration](#configuration)) and creates `REMOTE_EXCLUDE.md`. Idempotent, so re-running is safe.

**2. Declare your local-only paths.** Edit `REMOTE_EXCLUDE.md` to list the paths you want kept
local (one git pathspec per line, e.g. `.planning/`), then commit it on your branch:

    git add REMOTE_EXCLUDE.md && git commit -m "Track local-only paths"

**3. Work as usual.** Commit everything — public changes *and* the local-only files — to your
private branch. That's where they live, with full history, and they never get pushed:

    git add -A && git commit -m "your work"

**4. Publish when ready.** Run the **`publish`** skill with a one-line summary. It squashes your
branch's work onto the remote tip, strips the `REMOTE_EXCLUDE` paths, and prints three commands —
**review**, **push**, **tidy**. Review the diff, then run the printed `push` yourself; `publish`
never pushes for you.

Run the **`doctor`** skill anytime to confirm the setup is healthy and nothing private has leaked.

## Configuration
clean-remote stores its settings in **git config** — the same mechanism as `user.name` or
`remote.origin.url`. `setup` writes them with `git config clean-remote.<key> <value>`, which
lands in the repo's local config file (`.git/config`). Git never tracks its own config, so these
settings are **per-repo, local, and never pushed** by construction — which is also why a fresh
clone starts without them (re-run `setup` there).

| key | meaning | default |
|-----|---------|---------|
| `clean-remote.source` | private working branch (carries the local-only files) | current branch at setup |
| `clean-remote.remote` | the remote you publish to — and the one the pre-push guard protects | `origin` |
| `clean-remote.publishBranch` | public branch on that remote | the remote's default branch, else `main` |

Set them at setup time with env vars — `CR_SOURCE`, `CR_REMOTE`, `CR_PUBLISH` — or change any
key later, e.g. `git config clean-remote.publishBranch develop`. Inspect the current values with
`git config --get-regexp '^clean-remote\.'`. The skills read these (falling back to the defaults
above), so you rarely pass anything by hand.

`REMOTE_EXCLUDE.md` (repo root) is the path list — one git pathspec per line, `#` comments
allowed. Unlike the git-config settings above, it **is** tracked: committed on your private
branch (with history) and listing itself, so the policy travels with the branch but never reaches
the remote.

## Notes & limits
- **Shared history required.** The private branch must share history with the remote's public
  branch for a clean squash-publish (it normally does — it descends from it). `doctor` checks
  this; if they've diverged with no common ancestor, publish conflicts and you reconcile by hand.
- **One squashed commit per publish.** Each publish puts a single scrubbed commit on top of the
  remote tip; your commit-by-commit private history stays local. Great for a clean public log —
  not a mirror of your local commits.
- **The pre-push guard stops accidents, it is not a security boundary.** It's bypassable with
  `git push --no-verify`, and it only guards the **one** remote named in `clean-remote.remote` —
  pushes to any *other* remote (a second fork, say) aren't checked. Point that config at the
  remote you actually push to.
- **The setup is local and unversioned — re-run `setup` after a fresh clone.** The hook lives in
  `.git/hooks/` and `worktree.baseRef=head` lives in `.claude/settings.local.json` (which Claude
  Code gitignores by default); neither is committed. Until you re-run `setup`, the guard is absent
  and new worktrees branch from the remote instead of your local line.
- **Single-writer model.** The remote is a publish target. If others push to it, `git pull` works
  (shared history), but heavy multi-writer collaboration on the *private* line is out of scope.
