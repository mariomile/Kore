# Share sheet: full content, any folder (spec for Kore Native iPhone)

Mario 2026-12-16 ("Vai"): when he shares a link, a YouTube video or an article from the iPhone, Kore saves the whole content (article text, video transcript) and he picks exactly where: today's daily or ANY folder of the vault, at any depth (e.g. his raw/Input folders for a later ingest). Tauri iPhone is the spec; this file says what it does so Native matches it.

Mock (approved look pending): /mnt/project-files/analisi/share-ovunque-2026-12-16/mock-light.png, mock-dark.png

## Where (three rows, unchanged order)
1. Today: unchanged (link under `## [[Links]]`).
2. A note…: unchanged (end of the chosen note).
3. A folder… (was "New note"). Icon folder. Unselected detail: "A new note in any folder". Selected: title = folder breadcrumb (`Input › Videos`, root = `Vault`), detail = `New note · transcript saved` (video) / `New note · full text saved` (page) / `New note · post saved` (X) / `New note` (files). Save button: `Save to <last folder name>` (root: `Save to Vault`).

## Folder page (pushed from row 3)
- Title field (named after the page, editable), then a search field "Search folders".
- Empty query: "Recent" group = last 3 folders a new note went in (newest first, only folders that still exist, the vault's new-note folder fills in), then "All folders" = Vault top + top-level folders.
- Each row: tap = choose that folder (check mark). A folder with subfolders has a round chevron button at the row end that pushes its level.
- Level page: "Save in <name>" (the folder itself) first, then its subfolders; its own search "Search in <name>" scoped under it.
- Detail lines: `7 folders · 1,904 notes` (notes counted recursively) or `52 notes`; search/recent rows show the breadcrumb `Input › Videos · 52 notes`.
- Set-aside folders (names starting `_` or `.`, or archive/archives/archived/archivio/old/trash) sink to the end of each level and of search results, never hidden.
- Search: every word must be in the path; rank = name equals last word, starts with it, contains it, else parent-only; then shallower first; set-aside last.
- Footnote: "Today gets a link to the new note."

## How
- For a page or a video going to a folder, the Text/Transcript look is not offered (the full text is always saved there); a remembered Text look shows as Card. Footnote under the looks: "The full transcript (text / post) goes in the note, with link, author and date as properties."

## The note it writes (one note per source)
Path: `<folder>/<slug of title>.md`. Today's daily gets `[[slug|Title]]` under `## [[Links]]`.

```
---
id: <ulid>
url: https://www.youtube.com/watch?v=…
source: YouTube            # X, YouTube, else host without www.
author: Some Channel       # article byline, YouTube channel, "@handle" for X; omitted when unknown
published: 2019-03-13      # article only, ISO day when the page gives an ISO date; omitted otherwise
captured: 2026-12-16       # local day of the share
---
# Title

<link in the chosen look: card = bare URL, link = [Title](url), compact/large = ```embed block, embed/video = ![](url)>

> selected text, when the share carried a selection

Thought, when added

## Transcript              # video; "## Page Text" for an article

*Captions: English (auto-generated)*

<full transcript / article Markdown, cut at 200,000 chars on a paragraph>
```
- X post with the Post look: the body is the agreed Markdown post card (list item, byline, [[X posts]], quoted words/photos, thought inside the item), no text section.
- Offline or unreadable page: same note with the link only (no section). The save never waits on the network.
- Tauri code: packages/core/src/actions/placed-capture.ts (`sourceNoteSource`), share-targets.ts (folders at every depth), gen/apple/ShareExtension (ShareChoices.swift tree/search/recents, ShareView.swift FolderPage/FolderLevel/FolderGroup).
