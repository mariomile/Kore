# Block-based editor for Kore native: research

Date: 2026-12-17. Every claim carries its source. "Not stated" means the source does not say it, not that the feature is missing.

## TL;DR

- **No open-source Swift library gives you "Craft/Notion blocks + exact Markdown round-trip" off the shelf.** The closest pieces are architectures to copy, not libraries to adopt.
- **The caret-over-letter bug is a symptom of the hiding technique, not of UITextView.** Collapsing `- ` with negative kern or tiny fonts leaves the characters in the layout, so the caret has two valid positions at the same x. Apple's own guidance for TextKit 2 is "custom layout fragment + manage cursor and selection yourself", with no code ([Apple DTS answer](https://developer.apple.com/forums/thread/776824)).
- **The caret jumps in long notes are a known TextKit 2 limitation**: document height is an estimate that "frequently changes value significantly" ([krzyzanowskim, TextKit 2 the promised land](https://blog.krzyzanowskim.com/2025/08/14/textkit-2-the-promised-land/)). Drafts warns its TextKit 2 mode can be slower "if you have very long drafts" ([Drafts forum](https://forums.getdrafts.com/t/modern-vs-legacy-editor-mode/16404)).
- **Recommendation:** build the block editor as a list of per-block text views (Pilcrow / Craft model), where line markers (`- `, `- [ ] `, `#`, `>`) never enter a text view at all. Fallback if cross-paragraph text selection is non-negotiable: keep one UITextView but switch it to TextKit 1 with null glyphs (the Lexical iOS / Drafts legacy pattern).

## 1. Open-source native editors

| Project | License | Last activity | Stars | iOS | Hidden Markdown syntax | Notes |
|---|---|---|---|---|---|---|
| [STTextView](https://github.com/krzyzanowskim/STTextView) | GPL v3, commercial license on request | release 2.4.1, 2026-09-08 | 1.6k | Yes, iOS 16+ (UIKit target) | No | TextKit 2 custom view, plugins (Tree-sitter, Neon, annotations). Code editor oriented. GPL is a problem for App Store distribution ([FSF on App Store](https://www.fsf.org/news/2010-05-app-store-compliance)), so it means buying a license. |
| [Runestone](https://github.com/simonbs/Runestone) | MIT | release 0.5.2 2026-03-25, commits 2026-12-07 | 3.3k | Yes, iPhone/iPad focus | No hiding, but code folding exists (incl. a Markdown folding example) | Own Core Text engine, not TextKit. Author: building a great editor means "workaround upon workaround or you drop down to Core Text". Code editor, not prose blocks. |
| [CodeEditTextView](https://github.com/CodeEditApp/CodeEditTextView) | MIT | release 0.12.1, 2025-07-30 | 186 | No (macOS) | No | Not usable on iPhone. |
| [Textual](https://github.com/gonzalezreal/textual) (successor of swift-markdown-ui) | MIT | 0.5.0, 2026-06-15 | 938 | Yes | n/a | **Renders** Markdown in SwiftUI. Not an editor. |
| [Lexical iOS](https://github.com/meta/lexical-ios) (Meta) | MIT | commits 2026-12-17, last tagged 0.2.0 (2023) | 665 | Yes, iOS 13+ | Not needed: model is a node tree, not text | Single text view on **TextKit 1** (custom `NSLayoutManager` subclass with custom drawing hooks, `Lexical/TextKit/LayoutManager.swift`). Decorator nodes host views inline. Markdown plugin is **export only** via swift-markdown `format()`, so no exact round-trip. "Pre-release with no guarantee of support", used in Meta apps. Best reference for "one text view, structure drawn, not typed". |
| [Proton](https://github.com/rajdeep/proton) | Apache 2.0 | release 0.8.33.1 2024-04, commits 2025-04 | 1.4k | Yes | No | Rich text, attachments host any UIView, nested editors "to nth nesting level". Slowing down. |
| [Aztec iOS](https://github.com/wordpress-mobile/AztecEditor-iOS) (WordPress) | MPL 2.0 | 2026-12 commits | 667 | Yes | HTML, not Markdown | Single UITextView, production at WordPress. |
| [RichTextKit](https://github.com/danielsaidi/RichTextKit) | MIT | 2026-06 | 1.3k | Yes | No | SwiftUI wrapper around UITextView. Not structural. |
| [Pilcrow](https://github.com/zachwaugh/pilcrow) | MIT | 2021-11 (dead) | 58 | Yes | n/a | **The architecture to copy**: `Document` = array of `Block`s, each "renders as its own cell/row in a UICollectionView or UITableView". Author: most flexible long-term "at the cost of losing some text editing niceties". |
| [editor.js-kit-ios](https://github.com/Upstarts/editor.js-kit-ios) | MIT | old | small | Yes | n/a | UICollectionView block **renderer**, read only. |
| [Notepad](https://github.com/ruddfawcett/Notepad), [HighlightedTextEditor](https://github.com/kyle-n/HighlightedTextEditor) | MIT | 2021 / 2024 | 0.9k / 0.8k | Yes | No, syntax highlighting only | Toy level. |
| [MarkEdit](https://github.com/MarkEdit-app/MarkEdit) | MIT | 2026-12 | 6.1k | macOS | CM6 | CodeMirror 6 in a WKWebView. Proof that the "web editor in native shell" route is the one most Markdown apps take. |

Apple sample: [Using TextKit 2 to interact with text](https://developer.apple.com/documentation/uikit/using-textkit-2-to-interact-with-text) (from WWDC21 [Meet TextKit 2](https://developer.apple.com/videos/play/wwdc2021/10061/)): custom view, custom layout fragments, comments hidden by telling the content manager not to enumerate those paragraphs. It hides **whole paragraphs**, never characters inside a line.

Not verified: IME/marked text and VoiceOver quality for any of these. None of the READMEs document them (STTextView lists a marked-text bug for a Chinese keyboard). Only the UITextView-based ones (Lexical, Aztec, RichTextKit, Pilcrow cells) get them for free from UIKit.

## 2. How the reference apps do it

| App | Engine | One view vs per block | Hidden syntax | Cross-block selection | Source |
|---|---|---|---|---|---|
| Craft | Native, own components, own layout system, no Auto Layout, no Apple UI components, 99% shared code | Every element is a block (third-party reading) | Not Markdown on disk | **Block-level** selection by swipe, not partial text across blocks | [Pragmatic Engineer](https://newsletter.pragmaticengineer.com/p/design-first-software-engineering), [Craft gestures](https://support.craft.do/en/introduction/mobile-features/gestures), [blakecrosley study](https://blakecrosley.com/guides/design/craft) |
| Notion iOS | Native editor in TestFlight beta since 2026-10-07, previously web; app UI moving to SwiftUI | Not published | Not Markdown | Partial text across blocks on mobile since 2022 (double tap, drag) | [iThinkDiff](https://www.ithinkdiff.com/notion-native-ios-editor-testflight-beta/), [MacRumors](https://www.macrumors.com/2026/06/12/notion-is-migrating-to-swiftui/), [Notion 2022 release](https://www.notion.com/en-gb/releases/2022-01-19) |
| Bear 2 (Panda, now also Lettera) | Fully rebuilt editor, redone twice; opens Moby Dick in 55 ms | Not published (one document flow from the UX) | Hidden by default, shown when you click into it; users report editing hidden syntax as confusing | n/a | [Bear blog](https://blog.bear.app/2023/08/behind-the-scenes-of-the-journey-to-bear-2/), [Panda notes](https://community.bear.app/t/panda-release-notes-1-0-532-markdown-hiding-and-headers/652), [Bear community](https://community.bear.app/t/markdown-hiding-syntax-highlighting-vs-rich-text/9919) |
| Obsidian mobile | CodeMirror 6 in a web view (Capacitor per users); 1.16 (2026-12-02) made chrome native, not the editor | One editor | Live Preview hides syntax off the cursor line; lines shift when it toggles | Native text selection | [Obsidian forum](https://forum.obsidian.md/t/what-technology-obsidian-mobile-is-developed-with/40125), [1.16 changelog](https://obsidian.md/changelog/2026-12-02-mobile-v1.16.0/) |
| Drafts | UITextView, TextKit 1 default, TextKit 2 opt-in "Modern" mode | One view | Highlighting only | Native | [Drafts forum](https://forums.getdrafts.com/t/modern-vs-legacy-editor-mode/16404) |
| Ulysses | Own Markdown XL | One view | "Not possible to hide all the markup"; themes dim it | Native | [Ulysses help](https://help.ulysses.app/editor/markup) |
| Paper (solo dev) | TextKit 1 | One view | Dims tags with attributes, does not hide | Native | [dev.to](https://dev.to/mihhail/nerdy-internals-of-an-apple-text-editor-10fd) |
| Apple Notes, iA Writer, Things | Nothing public on internals found | | | | |

Pattern: apps that **hide** Markdown in one text view (Bear, Obsidian) wrote their own engine or use CodeMirror. Apps that stay on UITextView **dim** the syntax (Drafts, Ulysses, Paper). Apps with blocks (Craft, Notion) don't store Markdown and accept block-level multi-selection (Craft) or built cross-block selection themselves (Notion, took years).

## 3. The caret-over-glyph problem

Why it happens: with negative kern or a collapsed font, `- ` is still laid out. Index 0 (before `-`) and index 2 (after the space) map to almost the same x, and UIKit's caret and hit-testing pick by glyph geometry, so the caret lands "inside" the first letter or on the wrong side. Overriding `caretRect` fixes the drawing but not hit-testing, selection handles, or arrow-key movement.

| Technique | TextKit | What it does | Caret | Source |
|---|---|---|---|---|
| `layoutManager(_:shouldGenerateGlyphs:properties:...)` returning `.null` (or `.controlCharacter` + zero width) for hidden ranges | 1 | Characters stay in storage, produce no glyph and no advance | Clean geometry; still snap selection out of hidden ranges in `textViewDidChangeSelection`. Pitfall: a glyph run must not start with a null glyph, edits can throw | [Apple forum (TK1 recipe in the question)](https://developer.apple.com/forums/thread/776824), [cocoa-dev 2008](https://lists.apple.com/archives/Cocoa-dev/2008/Mar/msg01240.html), [SO via kiwix](https://kiwix.lema.org/stackoverflow.com_en_all_2023-11/questions/73258459/remove-markdown-characters-with-textkit) |
| Custom `NSTextLayoutFragment` via `textLayoutManager(_:textLayoutFragmentFor:in:)` that skips hidden ranges when drawing | 2 | **Apple DTS recommendation** | You must "manage the cursor and selection" yourself; drawing skip does not change line geometry, so the caret still sees the hidden width | [Apple DTS](https://developer.apple.com/forums/thread/776824) |
| `NSTextContentStorageDelegate.textContentStorage(_:textParagraphWith:)` returning a substitute paragraph | 2 | Change attributes per paragraph | Changing the string breaks location mapping; known bugs: lists stop rendering, duplicate elements after edits | [docs](https://developer.apple.com/documentation/appkit/nstextcontentstoragedelegate/textcontentstorage(_:textparagraphwith:)), [list bug](https://developer.apple.com/forums/thread/786321), [duplicates](https://developer.apple.com/forums/thread/744124) |
| `textContentManager(_:shouldEnumerate:)` | 2 | Hides **whole paragraphs** (collapse, folding) | Fine, but only paragraph granularity | [WWDC26 "Elevate your app's text experience"](https://developer.apple.com/videos/play/wwdc2026/370/), [WWDC21](https://developer.apple.com/videos/play/wwdc2021/10061/) |
| Don't put the marker in the text view: bullet/checkbox drawn or real view, text indented by paragraph style | any | Lexical custom drawing hooks; per-block cells | Problem disappears for line markers | [Lexical LayoutManager](https://github.com/meta/lexical-ios), [Pilcrow](https://github.com/zachwaugh/pilcrow) |
| Custom engine on Core Text | none | Full control | You own input, selection, VoiceOver, IME | [Runestone](https://github.com/simonbs/Runestone), [WWDC26](https://developer.apple.com/videos/play/wwdc2026/370/) |

What Apple recommends: TextKit 2 has no character hiding; use a custom layout fragment and own the caret ([DTS](https://developer.apple.com/forums/thread/776824)). WWDC26 tells you to start from UITextView and extend it through new viewport hooks (`configureRenderingSurface`, `didLayout`, attachment view providers with reuse) and shows only paragraph-level collapse ([WWDC26](https://developer.apple.com/videos/play/wwdc2026/370/)). Nothing from Apple covers inline hiding with a correct caret.

## 4. Recommendation

### Option 1 (recommended): per-block text views, Craft/Pilcrow architecture

- A `UICollectionView` list; each block (paragraph, heading, list item, task, quote, code fence, frontmatter, embed) is one cell. Text blocks hold one small `UITextView`.
- Line-level syntax never enters the text view: the block type owns it and renders the bullet, checkbox, heading level, quote bar as real views. This removes the whole class of caret-after-hidden-marker bugs.
- Long notes stop jumping: each text view lays out a few lines with exact height; the list virtualises.
- Round-trip: parse into blocks that keep their **exact source slice**; an untouched block is written back byte for byte, an edited block re-serialises only itself. Do not use swift-markdown `format()` for writing (it normalises, as Lexical's Markdown export does).
- Inline syntax (`**`, `[[ ]]`, `#tag`) stays inside a block. Use the Bear/Obsidian rule: show raw syntax in the focused block, styled in the others. No hiding while editing = no caret fight.
- Multi-block selection like Craft: block-level (swipe/drag selects whole blocks), native text selection inside one block. Partial text across blocks is the hard part Notion took years to ship; leave it out at first.

Product risk: **large** (new editor surface: focus hand-off between cells on Return/Backspace, keyboard staying up across cells, undo across blocks, multi-paragraph paste splitting into blocks, find in note, VoiceOver order, Writing Tools only per block). Matches the requested Notion/Craft experience.

Keep: Markdown parsing knowledge and styler (now per block, smaller), file IO and sync, toolbar, wiki-link/tag/task logic. Replace: whole-note UITextView, kern/collapsed-font hiding, caret rect overrides, long-note scroll workarounds.

### Option 2 (fallback): one UITextView, change the hiding technique

- Create the text view on TextKit 1 (`UITextView(usingTextLayoutManager: false)`), hide syntax with `shouldGenerateGlyphs` null glyphs, draw bullets/checkboxes in a `NSLayoutManager` subclass (Lexical pattern), snap selection out of hidden ranges.
- TextKit 1 does full non-estimated layout, which also targets the long-note jumps.

Product risk: **medium** (one file family rewritten, the rest unchanged). Costs: no block UX (drag blocks, block menus), loses the full Writing Tools experience that Drafts gets only on TextKit 2, TextKit 1 is legacy at Apple.

Keep: almost everything. Replace: the hiding technique and caret overrides.

### Rejected

- **Adopt a library**: none fits. STTextView is GPL and code oriented, Runestone and CodeEditTextView are code editors, Textual is read-only, Lexical's Markdown is export only, Proton is slowing down.
- **Stay on TextKit 2 with custom layout fragments**: it is what Apple suggests, but the caret work is all ours and the long-note height estimate remains.

### Next steps

1. Decide whether partial-text selection across paragraphs is required at launch (decides Option 1 vs 2).
2. If Option 1: spike a list with 3 block types (paragraph, list item, task) on a 5,000-line real note: Return/Backspace across cells, keyboard never dropping, exact byte round-trip on save.
3. If Option 2: spike TextKit 1 + null glyphs on the same note and re-run the existing caret and long-note checks.
