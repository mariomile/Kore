# Kore Cloud: Versions and Recently deleted (spec for every client)

Approved by Mario on 2026-12-13 ("Va bene, costruiscilo"). Tauri implementation: https://github.com/mariomile/Kore/pull/1000 (screenshots in the PR body).

## Worker 0.8.6
- `note_versions` rows carry `device`, `replacedByDevice` and `why`.
- `POST /sync/push`: a write accepts `why` (string, max 200). Send it once, on the write that restores a version, as `Restored the version of <ISO writtenAt>`. Kore Cloud then keeps the text that write replaces.
- `GET /sync/history?path=&limit=50&source=1` returns `{ live: {version, author, device, why, writtenAt} | null, versions: [... each with source] }`.
- `GET /sync/version?id=` returns one kept text. `GET /sync/trash?limit=100` returns each deleted note's last kept version.

## Who wrote it
- An author that is set is an agent: show its name and logo.
- A device of `owner` or `owner:*` is the Mac.
- `device:<id>`: look it up in `GET /devices` and show its kind (iPhone/iPad/Mac), or its own name when two devices share a kind.
- Say "This Mac" / "This iPhone" when it is the current device.

## Versions list
- The current text comes first, labelled "Now". Rows are grouped by day: Today, Yesterday, weekday, date.
- Each row has a round writer tile, the writer's name, a summary and the time.
- Summary: `+N −M lines` / `Created` / `Earliest kept` / `Restored a version` / `“why”`.
- Skip a version whose text equals its neighbour's.
- Footer: "Kore Cloud keeps every version for 12 months. Restoring makes a new version, so nothing is ever lost."
- Mac: a section titled "Versions" in the right rail. iPhone: the note's ••• menu, Versions, opens a sheet.

## Preview
- The version is shown in the note's own page against the version before it. Added words get a soft green wash; removed ones are struck through on soft red.
- Use a word-level diff when line counts match and at most 60% of words changed; otherwise mark whole lines. Code fences are never marked.
- Mac: a sticky floating pill reading "Version of Today 7:05 · iPad", with Back to current (surface-hover pill) and Restore (accent pill with a restart icon). Esc goes back.
- iPhone: the same as a bottom glass card above the tab bar: the label on top, then two h-11 pill buttons.
- Backlinks are hidden while previewing.

## Recently deleted
- Mac: a sidebar row above the vault footer opens a page. iPhone: a row under All notes in the Notes tab. Show either only when Kore Cloud is on.
- Each row shows the file name, "<folder> · deleted on iPhone / on this Mac / by Claude", and the time.
- Restore: on Mac, an accent pill that appears on hover. On iPhone, a round accent-soft restart button that is always visible.
- Restore writes the note to its own path, or `X (restored).md`, `X (restored 2).md` and so on if the name is taken (up to 20 tries), then opens it.

## Sync safety
- With no agreed base and a private local note, `apply()` leaves both notes alone. Never join, and never purge.
