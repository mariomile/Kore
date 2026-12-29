# Kore, always on

Kore's MCP server can run on a machine that never sleeps, over a git clone of
the vault, so every agent (Claude on the web and the phone, ChatGPT, Grok bot,
Codex, Claude Code anywhere) reaches the same memory whether or not a Mac is
awake. Nothing here needs the desktop or mobile app: a vault that only ever
lives in git and is only ever used by agents works the same way. The app, when
there is one, is just another writer to the same repository.

This is Plan 32's slice 2. The pieces:

- `kore index` (Plan 32 prerequisite) builds the search index on the host.
- `kore mcp --http <addr> --sync` serves MCP and keeps the clone in step with
  its remote: it pulls and reindexes in the background, and commits and pushes
  every write an agent makes.
- `kore sync` is one pass of the same thing, for cron or for a look by hand.
  A pass that would delete 20 files or more pauses instead (files moved
  unchanged don't count), and `kore sync --confirm-deletions` lets it through.
- `kore sync --sources` also pulls Readwise and Granola into the vault and
  pushes the result, so those flows keep running with the Mac asleep and
  Obsidian closed (see below).
- `deploy/always-on/` has a Docker image and a systemd unit that wire it up.

## Two writers, one repository

The Mac (the app's git sync, Obsidian Git, or any job that commits and pushes)
and the host both push to one remote, for example
`github.com/<you>/<vault>`. Conflicts are the hard part, and the host avoids
them by construction instead of resolving them.

Every write an agent can make through Kore is a **structural** CLI operation:
append a bullet (`capture`, `append`), claim a new file (`new`), splice one
frontmatter key (`set`), add or remove one tag line (`tag`, `untag`), change one
task (`task`), keep one memory (`brain`), or replace one passage only if it is
unchanged (`edit`). None of them overwrites a note blindly. So the host records
the **operation**, not just its diff: each write becomes one line in a journal
(`.git/kore-sync/journal.jsonl`, outside the working tree) plus one commit that
names it in a `Kore-Operation` trailer. Only the host commits: the memory
kit's script, which commits on its own elsewhere, is told not to. When the
remote has moved, the host:

1. **fast-forwards** if it has nothing unpushed;
2. **rebases** its unpushed commits if they apply cleanly (a new note, a
   different file);
3. otherwise **replays**: aborts the rebase, resets to the remote, and re-runs
   each journaled operation through the CLI on top of the Mac's version, then
   pushes.

Replay goes through the same subcommands with the same arguments, so the
CLI's privacy rule (`private: true` notes are refused), path rules and write
rules apply again. The outcome is what the agent would have got had it
written a moment later: a bullet captured to today's daily lands after the
bullets the Mac added meanwhile. The host never commits conflict markers and
never stops syncing. An operation that no longer applies (the Mac deleted the
note) is not forced. The agent gets the answer of the last run, so of two agents
that claim one task at the same moment the second is told it was refused.

A commit the journal does not know (made by hand in the clone, or by an older
Kore) cannot be re-run, so it is put back on top of the remote as it is.

Whatever was written in the clone and is not in the result stays there on a
`kore-kept/<commit>` branch, and the log and `kore sync` name it under
`dropped`: an operation that no longer applies, a commit made by hand that
conflicts, a merge made by hand that settled a conflict or changed something of
its own, and a note edited by hand while an operation ran that had to be run
again. `git show kore-kept/<commit>:<note>` prints a kept note; delete the
branch when you have what you need.

A push the remote refuses because it moved is retried (fetch, integrate,
push) up to three times per pass. A remote that cannot be reached is not an
error: writes stay committed and journaled, survive a restart, and go out on
the next pass. A write leaves the journal only once it is pushed, and one that
is in the journal but nowhere in the history is run again, so a host killed at
any point neither loses a journaled write nor makes it twice. One killed before
the write reached the journal commits what the write left as it is.

One process works on the clone at a time: a `kore sync` started while the
server is in a pass or a write waits for it, and the other way round. The
lock goes when its process ends, however it ends. A host killed while it was
putting its commits on top of the remote's undoes that at the next start and
does it again. A rebase, merge or cherry-pick that you started in the clone is
yours: Kore writes and syncs nothing until you finish it or undo it, and says
so.

What the host does not solve: the **Mac** can still see a conflict when it
pulls the host's commit on top of an unpushed edit to the same lines. Kore's
own git sync commits such a conflict into the note as standard markers and
flags it for review (Plan 12), so it never wedges either. A Mac-side job that
only pushes and never pulls will be rejected once the host has pushed; it has
to `git pull --rebase` (or merge) before pushing.

Before each write the host pulls, so it writes on the freshest tree and a
replay is rare. After each pull that changed files, and after each write, it
runs `kore index`, so search sees the new state within one sync interval
(default 60 s) of a Mac push.

The clone must be dedicated to the host. `--sync` refuses to start on
uncommitted changes, and keeps `.kore/` (the index) out of history by
adding it to `.git/info/exclude`, never to the vault's own `.gitignore`. Host
commits are authored `Kore host <kore-host@localhost>` with subjects like
`kore: capture --to=daily/2026-11-04.md … (via MCP)`. A file changed in the
clone some other way while the host runs gets a commit of its own.

Only what Kore syncs goes out: the changes to files already in the history,
and new notes, attachments and asset descriptions. Any other new file (a
`.env`, a script, a hidden folder) stays in the clone, is never pushed and
stops nothing; `kore sync` says how many there are. The exception is when the
remote brings a file of the same name: git then refuses to replace it, and the
pass fails until you move it.

## Readwise and Granola on the host

Set `KORE_READWISE_TOKEN` and/or `KORE_GRANOLA_TOKEN` in the host's
environment. Where notes land comes from the vault's `.kore.json`, the
settings the apps share, so the host files them where the Mac and iPhone do;
`KORE_<SOURCE>_FOLDER`, `_PATTERN` and `_TAGS` override a field (see
`kore sources` in [cli.md](cli.md)). Then run `kore sync --sources` from a timer, for example every
15 minutes:

```cron
*/15 * * * * kore --graph /srv/vault sync --sources
```

It is an ordinary journaled write: `kore sources --since <last run>` is run,
committed as one `kore: sources …` commit and pushed. If the Mac's push wins
the race, the operation is replayed over the same window on top of the Mac's
version; the connector only appends what a note lacks, so a replay never
duplicates. If the replay fails, what the first run pulled is on the kept branch
only, and later runs start after it: take it from there, or run
`kore sources --since YYYY-MM-DD`. Run it on the host only, not also from the app on the Mac, or two
writers append the same highlights to the same note at once. The first run
imports nothing older than itself; run `kore sources --since YYYY-MM-DD` once
by hand to backfill.

## Run it with Docker

Build from the repository root, then run with a volume for the clone:

```bash
docker build -f deploy/always-on/Dockerfile -t kore-host .

docker run -d --name kore --restart unless-stopped \
  -v kore-vault:/vault -v kore-config:/home/node/.config/kore \
  -p 127.0.0.1:8765:8765 \
  -e KORE_VAULT_REPO=https://github.com/<you>/<vault>.git \
  -e KORE_GIT_TOKEN=<fine-grained PAT, Contents read/write, this repo only> \
  -e KORE_MCP_TOKEN=$(openssl rand -hex 32) \
  -e KORE_PUBLIC_URL=https://<host>.<tailnet>.ts.net \
  kore-host
```

On first start the entrypoint clones the vault, builds the index (about 13 s
for 5,000 notes), and serves `http://0.0.0.0:8765/mcp` with `--sync`. The git
token reaches git through a credential helper that reads the environment, so
it is never written into `.git/config`.

Each agent can have its own key (#321): pass them as `KORE_MCP_AGENTS`, or
mount a volume for the keys file and point `KORE_MCP_KEYS_FILE` at it (then
`docker exec kore kore keys add "Grok bot" --write`). Keep that file out of
`/vault`, or the host would commit it.

A vault that keeps memory with its cyber-brain kit asks before its script runs
on a new machine, this one included: `docker exec kore kore --graph /vault brain
trust`. The answer is kept in the `kore-config` volume; without it, every new
container asks again. Without Docker, run `kore --graph <vault> brain trust` as
the user the service runs as.

The server does not terminate TLS. Put an HTTPS tunnel in front of port 8765
(Tailscale Funnel: `tailscale funnel 8765`; or Cloudflare Tunnel) and use its
URL as `KORE_PUBLIC_URL`. Agents connect exactly as described in
[MCP server → Remote access over HTTP](cli.md#remote-access-over-http).

## Run it without Docker

On a small VPS: install `kore`, `kore-indexer.mjs` and `kore-sources.mjs` side by side
in `/usr/local/bin` (`cargo build --release -p kore-cli`,
`pnpm --filter @kore/core build:indexer` and `build:sources`), git, and
Node 22 for `kore sources`; copy
`deploy/always-on/entrypoint.sh` to `/usr/local/bin/kore-host`; clone the
vault as the service user; put the secrets in `/etc/kore-host.env`; then
install `deploy/always-on/kore-host.service` and
`systemctl enable --now kore-host`.

Any long-running shell works too:

```bash
kore --graph ~/vault index
KORE_MCP_TOKEN=… kore --graph ~/vault mcp --http 127.0.0.1:8765 --sync
```

## Limits

- Semantic (embedding) search stays an app pass; the host's search is the
  full-text and operator search.
- `edit_note` (`kore edit`) replaces a passage only if it still reads what
  the agent saw. It is journaled like the other writes; on replay, if the
  Mac changed that passage meanwhile, the guard refuses it: the Mac's text stays, and
  the edit is on a `kore-kept/…` branch.
- One host per vault. Two hosts would each replay over the other and stay
  correct, but nothing tests that setup.
