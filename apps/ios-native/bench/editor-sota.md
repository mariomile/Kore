# Kore Native editor vs the state of the art (December 2026)

Bar: the best mobile editor that can be built in December 2026, with Craft for iOS as the
primary reference, then Apple Notes (iOS 26/27), Bear 2 and Notion. This is an audit, no code
was changed.

How it was made:

- **SDK**: Xcode's `iPhoneOS27.2.sdk` on this Mac. Every API below was found in a header (path
  relative to `UIKit.framework/Headers/` unless noted). Nothing is cited from memory.
- **Native**: read from `apps/ios-native/KoreNative/UI/*` at `2c4cc7e1` (branch `kn-scroll`).
  Citations are `file:line`. Not run: the Simulator was in use by another session.
- **Tauri Kore**: skimmed `apps/desktop/src/editor/*` and `components/note-find-bar.tsx`.
- **Craft, Apple Notes, Bear, Notion**: public knowledge, not hands-on. Cells marked `?` are
  not verified. iOS 27 behaviour of Apple Notes is not verified at all.

## 1. SDK check: text APIs and what Native does with them

| API (header) | Since | Native |
|---|---|---|
| `UITextView(usingTextLayoutManager:)`, TextKit 2 (`UITextView.h:229`, conforms to `NSTextViewportLayoutControllerDelegate`) | 16 | **Uses**: `NoteEditor.swift:213`; custom `MarkerFragment: NSTextLayoutFragment` (`MarkdownStyler.swift:1371`); viewport reads in `BlockDrag.swift:102`, `NoteChrome.swift:618` |
| Viewport delegate hooks on UITextView, `textViewportLayoutControllerWillLayout/DidLayout`, `configureRenderingSurfaceForTextLayoutFragment` (`UITextView.h:339-351`, `NS_REQUIRES_SUPER`) | **27** | Misses. Would let the overlays (web embeds, cards, outline) sync with layout instead of polling |
| `NSTextViewportRenderingSurface` protocol (`NSTextViewportRenderingSurface.h:16`) | **27** | Misses |
| `NSTextAttachmentViewProvider` + `registerTextAttachmentViewProviderReusePolicy:forTextAttachmentViewProviderType:` (`UITextView.h:36-39, 336`), `cacheTextAttachmentViewProvider` / `retrieveCachedTextAttachmentViewProvider...` (`NSTextLayoutManager.h:388, 397`) | 15 / **27** | Misses. Cards and pictures are drawn by `MarkerFragment`; live embeds are views laid over the text (`WebEmbeds`) |
| `NSTextList`, `includesTextListMarkers` (`NSTextList.h:188`) | 7 / 26 | Misses (lists are Markdown text with hidden markers, `MarkdownStyler.swift:46-49`). Correct for a Markdown file; only matters for Writing Tools results |
| Writing Tools: `writingToolsBehavior`, `allowedWritingToolsResultOptions` (`UITextView.h:320, 323`), delegate `textViewWritingToolsWillBegin/DidEnd` (`UITextView.h:156, 163`), `writingToolsIgnoredRangesInEnclosingRange` (`UITextView.h:173`), `UIWritingToolsResultPresentationIntent` (`UITextInputTraits.h:225`, iOS 26) | 18 / 26 | **Half**: nothing set, so the system default applies to raw Markdown with invisible markers. No protected ranges, no pause of styler/autosave during a session |
| Writing Tools grammar in iOS 27: `showGrammarPresentationForRange:inContext:` (`UIWritingToolsCoordinator.h:527`), `requestsGrammarResultsForContext` (`:1092`), reasons `Accepted/Rejected/Temporary` (`:375-393`) | **27** | Misses (only relevant with a custom coordinator; UITextView gets it for free) |
| `grammarCheckingType` / `UITextGrammarCheckingType` (`UITextInputTraits.h:111-115, 264`) | **27** | Misses. Spell check and autocorrect follow prefs (`NoteEditor.swift:275-276`), grammar does not |
| `UITextChecker requestGrammarCheckingOfString:...` (`UITextChecker.h:42`) | **27** | Misses (not needed if the trait is set) |
| Genmoji: `supportsAdaptiveImageGlyph` (`UITextInput.h:262`) | 18 | Misses: Genmoji cannot be typed in a note |
| `inlinePredictionType` (`UITextInputTraits.h:260`) | 17 | Misses (system default) |
| `smartInsertDeleteType` (`UITextInputTraits.h:257`) | 11 | Misses (default); smart quotes/dashes are off on purpose (`NoteEditor.swift:278-279`), as Tauri |
| Find: `findInteractionEnabled` (`UITextView.h:299`), `UITextSearching supportsTextReplacement` / `replaceFoundTextInRange` (`UITextSearching.h:110, 129`) | 16 | Misses: no find in a note at all |
| Format panel: `textFormattingConfiguration` (`UITextView.h:333`), `UITextFormattingViewController` delegate (`UITextFormattingViewController.h:31`), `willBeginFormattingWithViewController` (`UITextView.h:187`) | 18 | Misses. It edits attributes, not Markdown, so it only fits behind a mapping layer |
| Link/item menus: `UITextItemTagAttributeName` (`UITextItem.h:14`), `primaryActionForTextItem`, `menuConfigurationForTextItem` (`UITextView.h:120, 131`) | 17 | Misses. Links open from a custom tap recognizer (`NoteEditor.swift:1571-1605`); no long-press preview or link menu |
| Multi-range editing: `selectedRanges`, `shouldChangeTextInRanges`, `editMenuForTextInRanges` (`UITextView.h:242, 64, 92`) | **26** | Uses the deprecated single-range forms (`NoteEditor.swift:569, 1621`) |
| `UITextPasteDelegate` / `pasteConfiguration` (`UITextPasteConfigurationSupporting.h:18`) | 11 | Misses; `paste(_:)` override instead (`NoteChrome.swift:187`, `NoteEditor.swift:1105`) |
| `UIKeyCommand.wantsPriorityOverSystemBehavior` (`UIKeyCommand.h:52`) | 15 | **Half**: one command, Escape, only while an overlay is up (`NoteChrome.swift:639-643`) |
| `UIDragInteraction.liftBehavior`, `allowsPointerDragBeforeLiftDelay` (`UIDragInteraction.h:43, 64, 69`) | **27** | Misses (block drag is a custom recognizer, `BlockDrag.swift:12`) |
| `NSTextSelectionNavigation convertInteractionPoint:toContainerAtLocation:` (`NSTextSelectionNavigation.h:361`) | **27** | Misses |
| `UIMenuLeaf.preferredImageVisibility` (`UIMenuLeaf.h:33`) | **27** | Misses |
| `UITextInputDelegate textWillChange/textDidChange` (`UITextInput.h:336`) | 3 | Misses: `edit(_:_:)` writes `textStorage` directly (`EditorUndo.swift:10-24`), so the keyboard is not told; QuickType and autocorrect context can go stale after list Return, slash, toolbar |
| `markedTextRange` (IME, dictation) | 3 | Misses: no guard anywhere; `shouldChangeTextIn` and the styler run during marked text (`NoteEditor.swift:569`) |
| SwiftUI `TextEditor(text: Binding<AttributedString>, selection: Binding<AttributedTextSelection>?)` (`SwiftUI.swiftinterface:4144`), `findNavigator` (`:3231`), `writingToolsBehavior` (`:2272`) | 26 | Not used, rightly: no viewport hooks, fragments or Markdown hiding. Keep UITextView |

## 2. Behaviour benchmark

Legend: `yes` / `part` / `no`; `?` = not verified.

| Feature | Craft | Apple Notes | Bear 2 | Notion | Tauri Kore | Native now | Gap | Effort |
|---|---|---|---|---|---|---|---|---|
| Typing feel, latency | Native, very smooth | Native | Native | Web view, laggy on long pages | WKWebView; 36 keys/s injected (`bench/results.md:47`) | TextKit 2; `keystroke_work` median 6.1 ms, **p95 10.0 ms, max 59 ms** (`bench/results.md:97`) | p95 over the 8 ms budget | medium |
| Caret, selection handles | System | System | System | System-ish | WebKit | System + optional smooth caret (`SmoothCaret.swift:8`); caret kept out of hidden list markers (`NoteEditor.swift:1453`) | Handles can still land inside hidden `**`, `[[` runs (`MarkdownStyler.swift:46`) ? | small |
| Lists, checklists: continue, indent, outdent, convert | yes, block "Turn into" | yes | yes | yes | yes (Meowdown) | yes: Return continues/exits (`NoteEditor.swift:1160`), backspace removes marker (`:575`), indent/outdent/cycle in bar (`:1236-1243`), Turn into sheet (`BlockSelection.swift:455`) | Tab/Shift-Tab on hardware keyboard missing | small |
| Block move | Long-press drag, drag handles | Drag checklist rows | no | Drag handle | Drag handle + motion (`block-drag.ts`) | Hold-and-drag with spring (`BlockDrag.swift:3-12`), toolbar up/down (`NoteEditor.swift:1244`) | No keyboard shortcut | small |
| Block selection | Swipe/tap select, multi | no | no | yes | yes (`block-selection-plugin.ts`) | yes, swipe mark + action bar (`BlockSelection.swift:95, 644, 700`) | parity | none |
| Slash menu | yes, rich | no | no | yes | yes | yes (`SlashMenu.swift:3-7`, `NoteEditor.swift:817-849`) | parity | none |
| Inline format (bold, italic, strike, code, highlight, link) | Toolbar + style picker + shortcuts | Aa panel | Toolbar + shortcuts | Selection toolbar | Formatting toolbar + Mod keys | **no**: bar has slash, list, task, link, tag, indent, move, image (`FormatBar.swift:11`); no Cmd+B | Biggest everyday gap | medium |
| Links: wiki, URL, preview, menu | Block links, previews, long-press menu | Note links (`>>`), previews | Wiki links | @-mentions, previews | `[[` autocomplete, link cards, layout menu (`link-layout-menu.tsx`) | `[[` and `#` suggestions in the bar (`NoteEditor.swift:657-670`), link cards (`LinkCards.swift:235`), tap opens (`:1590`) | No long-press preview/menu, no edit-link UI | medium |
| Backlinks | yes | no | yes | yes | yes | yes, footer (`BacklinkGroups.swift`, `NoteEditor.swift:226`) | parity | none |
| Find and replace in note | Find yes, replace ? | Find yes | Find + replace | Find yes | Find bar + vault replace (`note-find-bar.tsx`) | **no** | Missing a basic | small |
| Undo granularity | Per action ? | System | System | Per block ? | ProseMirror history | System typing coalescing + every editor edit undoable (`EditorUndo.swift:4-24`) | No action names ("Undo Move") | small |
| Paste rich text (web, Mail, Docs) | Keeps structure | Keeps formatting | Converts to Markdown | Converts to blocks | ProseMirror HTML parse ? | Plain text only (`NoteChrome.swift:187`, `allowsEditingTextAttributes` never set) | Headings, lists, links lost | medium |
| Paste URL | Link or card | Rich link | Link | Bookmark/embed menu | Card | Over a selection: `[words](url)`; alone: bare URL drawn as card (`NoteEditor.swift:1101-1126`) | No title fetch on inline paste | small |
| Paste/drop images | yes | yes | yes | yes | yes | yes, saved to assets (`NoteEditor.swift:1107-1141`, `NoteEditorEmbeds.swift:211-240`) | parity | none |
| Paste Markdown | Converts | as text ? | native | Converts | native | native (it is the file format) | parity | none |
| Copy out | Rich + Markdown | Rich | Markdown or rich | Markdown | Markdown ? | Raw Markdown string only (`BlockSelection.swift:538`) | Pasting into Mail shows `**` and `- [ ]` | small |
| Drag and drop out | Blocks to other apps | yes | yes | ? | n/a | Text drag only (UIKit default); blocks do not leave the note | Drag a block out as Markdown/rich | medium |
| Hardware keyboard shortcuts | Extensive | Standard set | Extensive | Extensive | Central keymap (`keymap.ts`) | Escape only (`NoteChrome.swift:639`) | Large gap on iPad/Magic Keyboard | small |
| Writing Tools | ? (has own AI) | Full, inline | Default UIKit ? | Own AI | WebKit default ? | Default, unprotected; own Ask AI in edit menu (`NoteEditor.swift:1621`) | Rewrites can eat hidden markers | medium |
| Genmoji | ? | yes | ? | no | no | no | Store as asset image | medium |
| Dictation | System | System | System | System | WebKit | System, but no `markedTextRange` guard | Possible restyle/edit fights while dictating ? | small |
| VoiceOver | ? | Good | ? | Weak | WebKit | Hidden 0.01 pt markers stay in the string (`MarkdownStyler.swift:46-49`): likely read aloud ?; no custom actions on blocks | Unverified, likely poor | medium |
| Dynamic Type | ? | yes | own sizes | yes | CSS | Fixed size from prefs (`Theme.swift:84`, `Appearance.swift:295`), no `UIFontMetrics` | Ignores system text size | small |
| Voice Control | ? | yes | ? | ? | ? | Toolbar items labelled (`FormatBar.swift:31-38`); in-text targets (checkbox, fold, link) are tap-recognizer only | Unverified | small |
| Large notes | Fast | Fast | Fast | Slow | Perf gate budgets | Viewport layout; measured on 23 KB only (`bench/results.md:83`) | 200 KB note unmeasured | small (measure) |
| Heading folds, zoom | Toggles/cards | Collapsible headings | Fold | Toggles | yes | yes (`HeadingFolds.swift:3-8`) | parity | none |

## 3. Ranked plan (impact x effort)

| Rank | Item | Impact | Effort |
|---|---|---|---|
| 1 | Find and replace | high | small |
| 2 | Hardware keyboard shortcuts | high (iPad, Magic Keyboard) | small |
| 3 | Inline formatting on the bar and edit menu | very high | medium |
| 4 | Writing Tools made safe for Markdown | high | medium |
| 5 | Keystroke p95 back under 8 ms + keyboard sync | high | medium |
| 6 | Rich paste in, rich copy out | high | medium |
| 7 | Link long-press preview and menu | medium | medium |
| 8 | Accessibility: Dynamic Type, VoiceOver, block actions | medium (high for the users it hits) | medium |
| 9 | Genmoji as asset images | low | medium |
| 10 | iOS 26 multi-range delegates, iOS 27 grammar trait | low | small |
| 11 | Embeds as `NSTextAttachmentViewProvider` with the iOS 27 reuse policy | medium (perf, correctness) | large |
| 12 | Drag a block out to other apps | low | medium |

### 1. Find and replace (small)

- **Build**: `findInteractionEnabled = true` on `NoteTextView` (`NoteEditor.swift:213` block). Cmd+F and
  a "Find in Note" entry in the note's actions menu call `findInteraction?.presentFindNavigator(showingReplace:)`.
  A match inside a folded section unfolds it (`HeadingFolds`); replace must reach `textViewDidChange`
  so the note saves.
- **API**: `UITextView.h:299`; replace via the built-in `UITextSearching` (`UITextSearching.h:110, 129`).
- **Test**: UI test: open a note, Cmd+F (`typeKey("f", modifierFlags: .command)`), type a word,
  replace all, read the file from the vault fixture.
- **Keystroke risk**: none on typing. Check that find highlights do not trigger a full restyle.
  **Not verified**: whether UIKit's replace on an editable TextKit 2 view goes through the delegate.

### 2. Hardware keyboard shortcuts (small)

- **Build**: in `NoteTextView.keyCommands` (`NoteChrome.swift:639`), add Cmd+B/I/Shift+X/E/K
  (wrap in `**`, `*`, `~~`, `` ` ``, `[]()`), Cmd+Opt+1..3 headings, Cmd+Shift+7/8/9 or Cmd+L
  list/checklist, Cmd+Return toggles the checkbox, Tab/Shift-Tab indent on list lines,
  Cmd+Opt+Up/Down move block. Route all through `Coordinator.apply` so they share the bar's code.
  Titles on every command so iPad's Cmd-hold overlay lists them.
- **API**: `UIKeyCommand`, `wantsPriorityOverSystemBehavior` for Tab (`UIKeyCommand.h:52`).
- **Test**: UI test per shortcut on a fixture note, assert the file text.
- **Keystroke risk**: none (`keyCommands` is read on modifier press, not per character).

### 3. Inline formatting (medium)

- **Build**: a Format group on the bar (Bold, Italic, Strike, Code, Highlight, Link) that wraps or
  unwraps the selection's Markdown, or toggles at the caret; the same actions as a "Format" submenu
  in the edit menu. The link action opens a small sheet (text + URL or note). Craft's model:
  formatting is one tap from the keyboard. Keep the system format panel out: it edits attributes,
  not Markdown.
- **API**: existing `FormatBar` + `editMenuForTextInRanges` (`UITextView.h:92`).
- **Test**: unit test the wrap/unwrap function (nested, partial overlap, across `[[links]]`);
  UI test: select a word, tap Bold, assert `**word**` in the file.
- **Keystroke risk**: none on typing; one paragraph restyle per action.

### 4. Writing Tools safe for Markdown (medium)

- **Build**: set `writingToolsBehavior = .complete` and `allowedWritingToolsResultOptions = [.plainText, .list]`
  only after proving list results come back as Markdown; otherwise `.plainText`. Implement
  `writingToolsIgnoredRangesInEnclosingRange` to protect frontmatter, code fences, embed and card
  lines, `[[links]]`, URLs and block ids. In `WillBegin` pause the caret-line reveal and autosave;
  in `DidEnd` run one full restyle and save. Private notes: `writingToolsBehavior = .none`, as Ask AI
  already refuses them (`NoteEditor.swift:1621-1624`).
- **API**: `UITextView.h:156, 163, 173, 320, 323`; `UITextInputTraits.h:225`.
- **Test**: unit test the ignored-ranges function on Markdown fixtures. Writing Tools itself
  needs a device with Apple Intelligence: manual check, screenshot before/after.
  **Not verified**: whether it runs on the Simulator.
- **Keystroke risk**: none; the ranges are computed only when a session starts.

### 5. Keystroke p95 under 8 ms, keyboard kept in sync (medium)

- **Build**: profile the v2 styler's caret-line reveal (+1 ms median, 59 ms first reveal,
  `bench/results.md:97-101`); restyle only the two lines that changed and defer link-card and
  fold-mark work to the next turn. Wrap `edit(_:_:)` (`EditorUndo.swift:10`) in
  `inputDelegate?.textWillChange/textDidChange`, and skip editor rewrites while `markedTextRange != nil`
  (IME, dictation).
- **API**: `UITextInputDelegate` (`UITextInput.h:336`), `markedTextRange`.
- **Test**: the existing `keystroke_work` timer over the 200-key run on the 23 KB note plus a new
  200 KB note (`bench/make-scroll-vault.py`); gate on p95 < 8 ms. UI test: dictation can't be
  automated; Japanese keyboard marked text can (type with the `ja` keyboard in a UI test).
- **Keystroke risk**: this item is the keystroke budget.

### 6. Rich paste in, rich copy out (medium)

- **Build**: paste reads `public.html` / `public.rtf` and converts headings, lists, checklists,
  bold/italic, links and images to Markdown; plain text stays the fallback. A URL pasted alone on
  a line asks once: link, card, or title link (Craft and Notion offer this). Copy writes both the
  Markdown string and an HTML/RTF rendering, so Mail and Docs get formatting.
- **API**: `UITextPasteDelegate` (`UITextPasteConfigurationSupporting.h:18`) or the existing
  `paste(in:)` (`NoteEditor.swift:1105`); `UIPasteboard` multi-type items for copy.
- **Test**: unit test the HTML to Markdown converter on fixtures (Safari, Mail, Google Docs, Notion
  exports). UI test: set the pasteboard, paste, read the file.
- **Keystroke risk**: none per key. Do not use `NSAttributedString(data:options:.html)` on the main
  thread for big pastes: it is slow and main-thread only.

### 7. Link long-press preview and menu (medium)

- **Build**: tag wiki links, URLs and tags with `UITextItemTagAttributeName` in the styler; the
  delegate returns the primary action (open, as today) and a menu with a preview: the note's first
  lines or the link card, plus Open, Copy Link, Edit Link, Remove Link, Turn into card/inline.
  This replaces part of the custom tap chain (`NoteEditor.swift:1590-1605`).
- **API**: `UITextItem.h:14`, `UITextView.h:120, 131, 140`.
- **Test**: UI test: long-press a `[[link]]`, assert the menu, tap Edit Link, assert the file.
- **Keystroke risk**: low; the tag is one more attribute in the paragraph restyle already running.

### 8. Accessibility (medium)

- **Build**: scale the note font with `UIFontMetrics(forTextStyle: .body).scaledFont(for:)` from the
  pref size and restyle on `UIContentSizeCategory.didChangeNotification`. Give VoiceOver the note
  without hidden markers (custom `accessibilityValue` / reading content per line, checkbox state as
  "checked/unchecked"). Add custom actions on the focused line: toggle task, move up/down, indent,
  fold. **Not verified**: what VoiceOver reads today for the 0.01 pt markers.
- **API**: `UIFontMetrics`, `accessibilityCustomActions`, `UIAccessibilityReadingContent`.
- **Test**: UI test with `XCUIApplication.performAccessibilityAudit()` on the note screen; manual
  VoiceOver pass on device; screenshots at the largest accessibility size, light and dark.
- **Keystroke risk**: none per key; the font scale only changes on a size switch (full restyle).

### Small items worth doing alongside

- `grammarCheckingType` (iOS 27, `UITextInputTraits.h:264`) tied to the spell check pref.
- `inlinePredictionType` set explicitly from the autocorrect pref (`UITextInputTraits.h:260`).
- Move to `shouldChangeTextInRanges` / `editMenuForTextInRanges` (iOS 26), since the single-range
  forms are deprecated (`UITextView.h:79`).
- Undo action names via `undoManager.setActionName` in `edit(_:_:)` callers ("Move Block", "Turn into").
- Genmoji: `supportsAdaptiveImageGlyph = true`, save each glyph's image to `assets/` and write
  `![](...)` inline, since Markdown cannot hold the glyph.

## 4. Not verified

- Craft, Bear and Notion behaviour: public knowledge, no hands-on test this session.
- Apple Notes on iOS 27: unknown beyond the SDK.
- Native behaviour was read from code, not run (Simulator busy). VoiceOver output, dictation,
  Writing Tools sessions and find-replace save path need a device or Simulator check.
- Tauri paste of rich HTML: assumed from ProseMirror defaults, not traced in Kore code.
