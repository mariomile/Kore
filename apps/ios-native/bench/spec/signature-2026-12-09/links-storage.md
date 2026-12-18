# Link display modes: how they live in the Markdown

Goal: one link, four looks (Mention, Card, Preview, Plain), stored so Tauri, native iOS and Obsidian agree, with no new syntax and nothing lost on a round trip.

Caveat: `links-6-modes.png` and `links-7-previews.png` are not in the spec folder (only `mocks2.html` and `sig-*.png` are), so the modes below come from the brief, not the mocks.

## 1. What exists today

### Tauri (the reference)

Four looks already exist, with a "Show link as" menu: Inline link, Compact, Card, Large (`apps/desktop/src/editor/link-layout-menu.tsx:21-25`). `link-layout.ts:7-15` states the contract in its header: Markdown stays portable, the look is the shape of the block.

| Shape in the file | Reads as | Source |
|---|---|---|
| Paragraph that is one bare `https://...` whose text is its own href | Card (live widget decoration, source hidden until the caret is on it) | `link-card-plugin.ts:19-21, 41-45, 59-81` (`BARE_URL = /^https?:\/\/\S+$/i`) |
| `[Title](url)` in its own paragraph | Plain inline link, never a card ("a card replaces a URL nobody wanted to read, never prose") | `link-card-plugin.ts:56-62`, `link-layout.ts:70-73` |
| ` ```embed\nURL\n``` ` | Card (default layout) | `packages/core/src/markdown/embed-block.ts:75, 113-115` |
| ` ```embed\nURL\nlayout: compact\|large\n``` ` | Compact / Large | `embed-block.ts:26-28, 71-83` |
| ` ```embed\n<iframe ...>\n``` ` and a bare pasted `<iframe>` paragraph | Sandboxed frame / iframe card | `embed-block.ts:64-66`, `iframe-card-plugin.ts:21-24` |
| `![](https://x.com/u/status/ID)` and `![](https://youtube.com/watch?v=ID)`, then optionally `<!-- {"snapshot":{"kind":"x-post"\|"youtube-video","data":{...}}} -->` right after | Full X post / YouTube player card (Meowdown post-embed) | `packages/core/src/actions/post-embed.ts:1-19`, `markdown/embed-snapshot.test.ts:6-12, 50-52`, Meowdown `dist/index.js:3763-3772, 4044-4060` |

Details that matter:

- Switching look rewrites the Markdown. Card to Inline link replaces the block with `[Title](url)` (`link-layout.ts:98-101`). Inline link to Compact/Large writes a fence. Card is a bare URL line or a one-line fence (`link-layout.ts:8-11`). So the choice already survives round trips because it is the shape itself.
- The snapshot comment is the only place Tauri stores fetched content inside a note. It is written once by Meowdown (`#persisting`, `index.js:4067-4080`), makes the card render offline and lets search read the post text (`embed-snapshot.test.ts:45-53`). The `--` in the JSON is escaped as `--` so CommonMark does not end the comment early (`embed-snapshot.test.ts:4-5`).
- Page previews (title, image, favicon) are not in the note. They are fetched through the bounded Rust `capture_meta_fetch` and kept in `localStorage` key `kore.linkPreviews`, 500 entries, 7 day freshness (`apps/desktop/src/lib/link-preview-store.ts:12-13`, `link-preview.ts:199-212, 288-319`). Per device, never synced. A `private: true` note never fetches (`link-preview-cards.tsx:9-14`).
- An X post saved by capture is a different, fully static shape: a list item byline `- ![|40](assets/x-avatar-<handle>.jpg) **Name** [@handle](x.com/handle) [5 Nov 2026](post-url) [[X posts]]`, then the post quoted with `> ` and photos as `![](...)`, all kept in the vault (`placed-capture.ts:127-210`). Readable in any Markdown app, offline by construction.
- There is no Mention (pill with favicon) look in Tauri. `[Title](url)` renders as an ordinary link mark.
- YouTube in a card: Play loads the provider iframe on click only, one player at a time, stops when scrolled away (`link-card-dom.ts:273-310`, `embed-player.ts` header). Start time is supported by `startSeconds` (`embed-player.ts:57`).

### Native iOS (`apps/ios-native/KoreNative/UI`)

| Shape | Behaviour | Source |
|---|---|---|
| Paragraph that is a bare URL, or `[url](url)` with identical text and href | Card above a hidden line | `EditorSyntax.swift:43-55`, `MarkdownStyler.swift:709-727` |
| ` ```embed ` fence with URL and `layout:` | Card / compact / large; fence reads as code until the preview arrives | `EmbedSyntax.swift:116-143`, `MarkdownStyler.swift:1008-1011` |
| `<iframe>` paragraph, ` ```embed ` HTML | Placeholder, "nothing loads until you show it" | `EmbedSyntax.swift:149-162`, `MarkdownStyler.swift:1012-1019` |
| X byline list item + indented `> ` quote | One soft card | `EditorSyntax.swift:196-237`, `HeadingFolds.swift:76-103` (avatar may be `<assets/...png>` for paths with spaces) |
| `![](https://...)` | Treated as a picture: web sources are fetched as images (`EditorImages.swift:30-47`). A YouTube or X page URL here fails and shows nothing. | `EditorImages.swift` |
| `<!-- {"snapshot":...} -->` | Not read. There is no `snapshot` in any Swift file. | grep |

Preview data: `LinkPreviews` (`LinkCards.swift:22-57`) fetches OG tags, the X syndication post, and YouTube oEmbed (`fetchVideo`, `LinkCards.swift:63`), and keeps them in `Caches/kore-link-previews.json`, 7 days, device local, never synced, `.kore/` untouched. Thumbnails and avatars are fetched through `EditorImages` web fetch, memory cached only. Preview kind `video` exists, but the card draws it like a page (`LinkCard.layout` forced to `.card` for non-pages, `LinkCards.swift:115`). No player, no Mention, no menu.

What does not sync: `.kore/` is git-ignored (`GitHubSyncEngine.swift:450-459, 483`, `docs/privacy.md:72`). Anything the product should sync must be in the note or in `assets/`.

## 2. How Obsidian renders each candidate (public behaviour)

| Syntax | Obsidian | Graceful? |
|---|---|---|
| Bare URL alone on a line | Clickable autolink text in Reading view and Live Preview. No card. | Yes (the link works) |
| `[Title](url)` | Titled link | Yes |
| `<url>` | Autolink, shown as the URL | Yes |
| `![](https://youtube.com/watch?v=ID)` | Obsidian special-cases this: it embeds the YouTube player (also Vimeo-style video URLs it recognises, and X/Twitter post embeds via the official embed). This is the native Obsidian way to embed a video. | Yes, and it is the same shape Tauri already writes |
| `![](https://x.com/u/status/ID)` | Obsidian renders the post in an iframe embed, mobile and desktop | Yes |
| `![](https://some-article.com/page)` | A broken image (it tries to load an image). `![title](url)` shows the title as alt text on failure. | No: shows a broken image icon |
| ` ```embed ` fence | A plain code block holding the URL (Obsidian has no `embed` fence) | Mostly: URL visible, not clickable |
| `<!-- {...} -->` after an image | Hidden comment | Yes |
| X byline list + `> ` quote (capture shape) | A list with a blockquote, avatar shown from `assets/` | Yes |

Consequence: `![](url)` is only safe where the URL is a known embeddable (YouTube, X, a few video hosts, direct image URLs). For an arbitrary article it breaks in Obsidian. So "Preview" cannot be one universal syntax.

## 3. Proposal

Start from your proposal, with three corrections found above.

| Mode | Markdown | Tauri today | Native today | Obsidian | Changes needed |
|---|---|---|---|---|---|
| Plain | `<url>` autolink, or `[url](url)` is NOT used for this (native already reads `[url](url)` as a card, `EditorSyntax.swift:47-55`) | `<url>` is not recognised as a plain look; an autolink is just a link mark. Works by accident. | `<url>` not matched by `cardURL`, so it is plain. Works by accident. | Autolink | Pin it as the explicit plain shape in both: never a card. Add "Plain link" to Tauri's menu (today it is "Inline link" = titled). |
| Mention | `[Title](url)` inline in a sentence, or alone in its paragraph | Ordinary link mark; no pill | Ordinary link; no pill | Titled link | Render a pill (favicon + title) on both, purely as styling of a link mark. No Markdown change. Keep "named link is never a card". |
| Card | Bare URL alone on its line (already the default), or ` ```embed ` with `layout: compact\|large` for the size variants | Done (`link-card-plugin.ts`, `embed-block.ts`) | Done (`MarkdownStyler.swift:709`, fence path) | Plain URL | None for the Markdown. Native needs the "Show link as" menu to write these shapes (Tauri's `applyLinkLook`, `link-layout.ts:61-102`, is the logic to mirror). |
| Preview | Embeddable hosts: `![](url)` with the snapshot comment. Everything else: ` ```embed\nurl\nlayout: large\n``` ` | X and YouTube done through Meowdown. Articles have only "Large" via the fence. | Not done: `![](x.com/...)` and `![](youtube...)` fetch as images and fail. | X and YouTube render natively. Article `![](url)` broken, so do not write it. | Native must treat `![](url)` as a post/video preview when the URL is X or YouTube (see below). Do not use `![](url)` for articles. |

Corrections to the starting proposal:

1. `<url>` as plain is fine, but the only reason it works is that neither app matches it. It has to become a written rule and a test in both, otherwise a future "link every URL" change breaks it.
2. `![](url)` as the universal Preview is unsafe for articles (Obsidian shows a broken image, and `EditorImages` on native tries to load the page as a picture). Use it only for hosts that have a player or post renderer, which is what Tauri already does. For articles, Preview is the existing `layout: large` fence.
3. Mention is not stored at all. It is the rendering of `[Title](url)` inside text, so nothing needs deciding in the file. The only open question is a titled link alone in its paragraph: stays a Mention, never promoted to a card.

### Per-link choice, with no new syntax

The look is the shape of the block, exactly as `link-layout.ts` does today. Round trip rules:

- Card to Preview/Large: bare URL becomes a fence (or `![](url)` for X/YouTube). Mention back: `[Title](url)`, using the cached title, falling back to the host (`inlineLinkMarkdown`, `link-layout.ts:55-59`). Plain: `<url>`.
- The title written into a Mention is a snapshot at switch time. Acceptable: it is the user's text from then on, like any link.
- Native never rewrites a block it did not change, so Tauri and Obsidian edits are never overwritten.

### Per-site defaults

A setting, not stored in a note: `{ "x.com": "preview", "youtube.com": "preview", "*": "card" }` in the app config, applied at the moment a URL is pasted or captured, when the app writes the Markdown shape for that default. An existing note is never restyled by a setting change, because the look lives in the file, not in the setting. This also keeps Obsidian output stable. Tauri's config dir is `kore/` (AGENTS.md naming section); native keeps it in `UserDefaults` until Tauri defines the key, then reads the same file if it travels with the vault (open question 3).

### Cached previews and offline

| Data | Where today | Proposed |
|---|---|---|
| Page title, description, image URL, favicon | Tauri `localStorage`; native `Caches/kore-link-previews.json` (both 7 days, device only) | Keep device-local. Rebuildable, large churn, no reason to sync. |
| Thumbnails / favicons as pixels | Tauri webview HTTP cache; native memory only | Native: add a disk cache in `Caches/` keyed by URL hash, so cards render offline. Not in the vault. |
| X post, YouTube video | Tauri: snapshot comment in the note (Preview shape); native: none | Read the snapshot comment natively (parse the same JSON, same `--` unescape). Written only by Tauri's Meowdown for now. |
| X post media, avatars | Captured X posts: `assets/x-*.jpg` in the vault (kept, synced) | Unchanged. This is the only fully offline, portable form. |

Rule: content that must survive a lost cache or reach Obsidian lives in the note or `assets/` (the snapshot comment, captured posts). Everything else is a device cache. Do not put previews in `.kore/` (git-ignored, `GitHubSyncEngine.swift:450`, and iCloud treats it as runtime state) and do not add a synced preview store.

Offline: a card whose preview is not cached shows the URL line as text (native's current behaviour, `MarkdownStyler.swift:710`, Tauri `link-card-plugin.ts:117-119`). A Preview with a snapshot renders fully offline (X post text, YouTube title and channel; the video itself needs the network). Images not cached are the title-only card.

### YouTube "Save moment"

Write a plain Markdown line under the video, in the note, at the caret after the block:

`- [12:34](https://youtu.be/ID?t=754) your note`

Why: a timestamped link works in Obsidian (opens YouTube at that second), in Tauri and in any editor, and needs no state. `embed-player.ts` already parses `?t=` (`startSeconds`, line 57), so a Tauri card can seek on click. Native seeks the player the same way. The label is the clock time; seconds come from the player's current time. Keep the id in the `youtu.be` short form so the line is stable if the original used `watch?v=`. Do not use a heading or custom marker.

## 4. Conflicts and migration

Conflicts found:

- `[url](url)` (text equals href) is a card on both: native by `EditorSyntax.swift:47-55`, Tauri because the paragraph text is a bare URL and the link mark's href equals it (`link-card-plugin.ts:56-81`). This is why Plain cannot be `[url](url)`. Not checked: whether Meowdown keeps `<url>` as text `<url>` (then not a card) or strips the brackets; test it in Tauri before relying on `<url>`.
- `![](url)` on native fetches as an image; on Tauri it is a post embed for X/YouTube. Native must branch on host before treating a web source as an image (`EditorImages.swift:30-47`).
- Native shows `video` previews as a plain card; Tauri's card has Play for any URL `embedPlayer` knows (`link-card-dom.ts:352-355`).
- Unknown `<!-- {...} -->` after an image: native shows it as text? Not checked. Needs a test.

Migration of existing notes: none. Every shape above is already valid in both apps and in Obsidian. Nothing rewrites a file. Notes that have `![](x.com/...)` without a snapshot just fetch on first open in Tauri, and show nothing in native until native learns the shape. The only user-visible change is native starting to render shapes that were silently broken.

## 5. Recommendation

- Keep the Markdown as it is. The look is the block's shape: bare URL = Card, ` ```embed ` with `layout:` = Compact/Large, `[Title](url)` = Mention, `<url>` = Plain, `![](url)` + snapshot comment = Preview for X and YouTube only.
- Preview for articles is the existing `large` fence. Never write `![](url)` for an arbitrary page: it is a broken image in Obsidian and in native today.
- Mention and Plain need no storage change, only rendering (a pill) and a rule that `<url>` is never a card.
- Defaults per site are an app setting applied at paste time. Caches stay device-local (`localStorage`, `Caches/`), never in `.kore/` and never synced. Anything that must be offline and portable is a snapshot comment or an `assets/` file.
- Save moment writes `- [12:34](https://youtu.be/ID?t=754)` on a new line under the video.
- Native work: menu that writes these shapes, read `![](x|youtube)` and the snapshot comment, a disk thumbnail cache, a YouTube player. Tauri work: the Plain item in the menu and the pill.

## 6. Open questions for Mario

1. Plain: is `<url>` acceptable? (`[url](url)` cannot be Plain, both apps draw it as a card.)
2. Should native write the X/YouTube snapshot comment too, or only read what Tauri wrote? Writing it makes notes self-contained offline but adds a ~1 to 4 KB JSON comment per post.
3. Where do per-site defaults live so both apps share them: a file in the vault (`kore/` config dir, synced) or a setting per device?
4. Mention for a link alone in its paragraph: keep it a Mention, or offer "Turn into card" on a long press only (my pick)?
5. Do you want Preview for non-embeddable articles at all beyond `large`, e.g. a snapshot of the article image and title stored in `assets/` for offline?

## Update 2026-12-14: one format for X posts

Mario chose (2026-12-14) one stored shape for every X post: the captured Markdown card above (`- ![|40](avatar) **Name** [@handle](…) [day](post-url) [[X posts]]`, words and photos quoted under it). Preview of an X post now writes that card (Native `XPostCard`: the head line at once, the read card in its place once the post is fetched); `![](x.com/…)` with a snapshot comment is no longer written, only read for old notes. YouTube keeps `![](url)`.
