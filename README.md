# clean-remote

A Claude Code plugin for the **local-overlay / clean-remote** workflow: keep planning and
agent-helper files tracked locally with full history, while the public remote stays clean.

## Why
Some files you want versioned locally — planning notes, agent instructions, design drafts —
but never on a public remote. The fragile way is to remember to scrub before each push. This
plugin makes the clean remote a property of the setup, not a habit:

- a **private working branch** carries the local-only files (committed, with history);
- **`REMOTE_EXCLUDE.md`** declares those paths and lists itself;
- **`publish`** builds one clean commit on top of the *remote tip* — carrying only the new
  work since the last publish, with those paths stripped — so the public history stays linear
  and each push fast-forwards;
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
`clean-remote:publish`, `clean-remote:sync`, `clean-remote:doctor`, and `clean-remote:uninstall`.

## Skills
| Skill | What it does |
|-------|--------------|
| `setup` | Stamp the repo: record config, create `REMOTE_EXCLUDE.md`, install the pre-push guard, set `worktree.baseRef=head`. Idempotent. |
| `publish` | Forward-port the private branch's new work onto the remote tip, strip `REMOTE_EXCLUDE` paths, leave a clean commit ready to push. Never pushes; never touches your tree. |
| `sync` | The reverse of publish: cherry-pick external public commits (e.g. a merged contributor PR) back into the private branch, so it stays a superset of the remote. Never moves your branch; hands back the apply command. |
| `doctor` | Verify the guard, settings, exclude list (incl. no `.gitignore` overlap), history relationship, pending external commits, and that nothing private already leaked. |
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

**4. Publish when ready.** Run the **`publish`** skill with a one-line summary. It forward-ports
your branch's new work onto the remote tip, strips the `REMOTE_EXCLUDE` paths, and prints three commands —
**review**, **push**, **tidy**. Review the diff, then run the printed `push` yourself; `publish`
never pushes for you.

**5. Pull contributions back (when a PR lands on the remote).** If someone merges a PR onto the
public branch, run the **`sync`** skill. It cherry-picks the external commit(s) onto a
`clean-remote/sync-*` branch and prints **review**, **apply**, **tidy** — apply it with the
printed `git merge --ff-only` to bring the work into your private branch. Publishing keeps the PR
either way, but syncing it back keeps your private branch the source of truth (and avoids a future
conflict if you later edit the same lines). See [Working with contributors](#working-with-contributors).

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
| `clean-remote.syncpoint` | last commit produced by `sync` — lets the next publish diff from *after* integrated PR work (managed automatically; honoured only while it's an ancestor of `source`) | unset until first `sync` |

Set them at setup time with env vars — `CR_SOURCE`, `CR_REMOTE`, `CR_PUBLISH` — or change any
key later, e.g. `git config clean-remote.publishBranch develop`. Inspect the current values with
`git config --get-regexp '^clean-remote\.'`. The skills read these (falling back to the defaults
above), so you rarely pass anything by hand.

`REMOTE_EXCLUDE.md` (repo root) is the path list — one git pathspec per line, `#` comments
allowed. Unlike the git-config settings above, it **is** tracked: committed on your private
branch (with history) and listing itself, so the policy travels with the branch but never reaches
the remote.

## Notes & limits
- **Incremental, conflict-free re-publishes.** Each publish forward-ports only the new work
  since the last one — tracked by a `clean-remote-source` trailer on the public commit — onto
  the current remote tip. Re-editing an already-published file just works, and commits made
  directly on the public branch (e.g. a merged PR) survive. A genuine overlap (the public
  branch changed the same lines as your new work) is surfaced for you to reconcile by hand,
  not forced. The first publish — and recovery after a private-history rewrite — instead
  resyncs your whole `source` minus excludes onto the remote tip; `doctor` reports the state.
- **One clean commit per publish.** Each publish puts a single scrubbed commit on top of the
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
- **Single-writer on the private line.** The private branch is yours; the public remote is a
  publish target that others can contribute to via PRs (see below). Heavy multi-writer
  collaboration on the *private* branch itself is out of scope.

## Working with contributors
The public branch is a normal branch — people can fork it, open PRs, and you can merge them on the
host (GitHub, etc.). clean-remote handles both directions:

- **Outbound (`publish`).** Each publish forward-ports your new private work *onto* the current
  remote tip, so a merged PR sitting on the public branch is **preserved**, never clobbered.
- **Inbound (`sync`).** A merged PR lives only on the public remote until you pull it back. Run
  **`sync`** to cherry-pick the external commits into your private branch (it skips your own
  publishes and anything already integrated, by patch-id). Apply the printed `git merge --ff-only`.

**Why sync back instead of just letting publish preserve it?** Your private branch is the source
of truth. If you *don't* integrate a PR, your branch silently lacks it — and the next time you
edit a line that PR also touched, publish hits a genuine "public changed the same lines" conflict.
Syncing keeps private ⊇ public, so that never happens. `sync` records a `clean-remote.syncpoint`
so the next publish diffs from *after* the integrated work; without it, publish's "last published"
marker would sit before the PR and conflict against a stale base.
