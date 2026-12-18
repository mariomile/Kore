# macos-design skill, applied to Kore Native iPhone

Source: https://github.com/davepoon/buildwithclaude/tree/main/plugins/all-skills/skills/macos-design (SKILL.md plus layout, interaction and visual references).
Kore's design system (CLAUDE.md "Design system: always, no exceptions" and docs/design.md) wins on every conflict; paths below are under `apps/ios-native/KoreNative/` in the modest-snyder-ee9034 worktree.

Parity note: Mario wants total Tauri/Native parity, so every change marked "lands on Tauri too" must ship on `apps/desktop/src/mobile/` in the same pass or it opens a new gap.

## Changes

1. **Motion through the Kore springs, everywhere**
   - Skill: every state change gets a transition, from one small set of curves and durations, never ad hoc.
   - Today: `Design/KoreMotion.swift:7-22` defines `koreSnappy/koreSmooth/koreBouncy/koreFade` with `.reduced(_:)`, but only 6 call sites use them. 131 `withAnimation`/`.animation` calls in 31 files use system `.snappy`, `.smooth(duration: 0.3)`, `.easeInOut(duration: 0.15)`, `.spring(duration: 0.42, bounce: 0.26)` and so on (e.g. `UI/ChatScreen.swift:538,567,658`, `UI/TodayScreen.swift:246,514-518`, `UI/BarVisibility.swift:43`). Even the shared `UI/PressScaleStyle.swift:8` uses `.snappy(duration: 0.18)` with no Reduce Motion check. Only ~20 views read `accessibilityReduceMotion`, so most motion ignores it, against docs/design.md "Reduce Motion turns every spring into the fade".
   - Change: replace each ad-hoc curve with the matching Kore spring and `.reduced(reduceMotion)`. Start with `PressScaleStyle` (it is on every round button). Leave the continuous loops (thinking glow, dictation dots) as they are, since there is no token for them.
   - Size: medium, ~31 files, ~130 one-line edits, no new API. Native only.
   - **cheap** (mechanical, low risk; PressScaleStyle alone is 1 line)

2. **Type sizes snap to the iPhone roles**
   - Skill: one fixed type scale, used by role, not by pixel.
   - Today: `Design/KoreTokens.gen.swift:4873-4884` defines the iPhone roles (28/17/17/16/15/13/12), and its comment says "never a size". Still, 243 `.font(.inter(N, ...))` calls pass raw sizes. 40 of them use 14pt, which is not an iPhone role (e.g. `GlassToast` at `UI/Components.swift:49,54`, `ClashBanner` at `:85`). The worst files are `UI/NoteProperties.swift` (21), `UI/LinkCards.swift` (15), `UI/BlockSelection.swift` (14).
   - Change: move every raw size to `.kore(.role)`. 14pt goes to `.control` (15) or `.secondary` (13), whichever the Tauri counterpart uses. Start with NoteProperties, because the properties editor is the screen Mario is complaining about right now.
   - Size: medium, ~25 files, ~240 edits.
   - **cheap** per file. Some ~1px visual shift is expected, so check screenshots.

3. **Shadow tiers as tokens, with their own dark values**
   - Skill: shadows are layered tiers, and dark mode needs stronger ones. Never invert a palette between modes.
   - Today: CSS owns `--shadow-sm/md/pop` per theme (`design-system/tokens/colors.css:160-172`), but `apps/ios-native/scripts/gen-tokens.mjs` emits no shadow tokens. Native shadows are hand-written, with one black opacity in both modes: `UI/ChatScreen.swift:1249` (0.12/24), `UI/FolderCard.swift:59,117` (0.06 and 0.2), `UI/HoldLink.swift:295-297` (0.18/24), `UI/BlockDrag.swift:317-361` (0.16/18).
   - Change: have gen-tokens emit the three tiers, light and dark, as Swift values, add a `.koreShadow(.md)` modifier, and replace the 5 sites. A resting card keeps no shadow (design.md "Shadows are for things that float").
   - Size: medium, generator + 1 modifier + 5 call sites, ~80 lines.
   - **not cheap** (touches the shared token pipeline and the generated file the Mac app compiles too)

4. **Empty states carry their one action**
   - Skill: an empty screen is centered, one line of text, one clear CTA, and the filters and toolbars are hidden.
   - Today: `EmptyState` already supports `action` (`UI/Components.swift:122-160`), but only Onboarding passes one (`UI/Onboarding.swift:244`). The rest describe a gesture in prose: "Tap + to write your first one." (`UI/NoteList.swift:1241`, `UI/GlobalSearch.swift:216`, `UI/NotesHome.swift:685`), "Tap ••• to write a note here." (`UI/NoteList.swift:1236`), "Add one: a date..." (`UI/NoteProperties.swift:69`, with no button).
   - Change: pass the real action: "New note" (the same path as the tab bar's +), "New note here" for an empty folder, "Add property" in NoteProperties. Keep the message one line. Tauri shows the same states as text-only `SearchMessage` (`apps/desktop/src/mobile/screens/all-notes.tsx:252`), so this lands on Tauri too.
   - Size: small, ~5 native call sites + ~3 Tauri, ~40 lines.
   - **cheap**

5. **Undo toast after list actions instead of silence**
   - Skill: optimistic UI. Update at once, confirm with a small toast that dismisses itself, offer undo, and revert on failure.
   - Today: `GlassToast` with an Undo action exists (`UI/Components.swift:33-69`) and Today and Tasks use it (`UI/TodayScreen.swift:123`, `UI/TasksScreen.swift:196`). The note row's Move, Pin and Delete (`UI/Components.swift:202-216,251-259`) show nothing on success. Delete is gated by a confirmation dialog, even though the note only goes to the recoverable trash.
   - Change: after Move show "Moved to <folder>" with Undo (move back), after Pin/Unpin a toast with no action, and replace the Delete dialog with "Moved to trash" plus Undo. Haptics: `success` for move, `warning` for delete (per the design.md table). Lands on Tauri too (`move-to-drawer.tsx`, `note-delete-dialog.tsx` have no toast).
   - Size: small-medium, 1 native file + 2-3 Tauri files, ~80 lines plus an undo path for move and trash.
   - **cheap** for move and pin. **Not cheap** for delete (it removes a confirmation, which is a product decision for Mario).

6. **App-level hardware keyboard shortcuts (iPad, Magic Keyboard)**
   - Skill: every primary action has a shortcut, with the platform conventions (⌘N, ⌘F, ⌘K, ⌘, , Esc) and a discoverable list.
   - Today: the editor has a full keymap that mirrors Tauri (`UI/NoteChrome.swift:1139-1170`). Its titled `UIKeyCommand`s already show in the iPadOS ⌘-hold overlay. Outside the editor there is nothing: `App/KoreNativeApp.swift:101` has a bare `WindowGroup` with no `.commands`, and no `.keyboardShortcut` anywhere. Global search opens only by pull-down (`UI/GlobalSearch.swift:39-46`) or a deep link (`App/KoreNativeApp.swift:580`).
   - Change: add `.commands` / `.keyboardShortcut` using Tauri's Mac bindings (`apps/desktop/src/lib/commands/app-commands.ts`): ⌘N New note, ⌘K Search, ⌘D Today, ⇧⌘A All notes, ⌘T Tasks, ⌘J Chat, ⌘F Find in note, ⌘, Settings, ⌘[ Back. Each one routes to an action the shell already has.
   - Size: small-medium, 1-2 files, ~60 lines.
   - **cheap**

7. **Drag notes out of lists, and onto folders**
   - Skill: drag and drop in both directions is required for a native feel, with a clear drop-target highlight.
   - Today: drops in work (files and images into the editor, `UI/NoteEditorEmbeds.swift:8-41,260-277`), and pins reorder (`UI/NotesHome.swift:222,277`). Note rows (`UI/Components.swift:243`) have no `.draggable`, so a note cannot be dragged into Messages or Mail, into another app on iPad, or onto a folder.
   - Change: make the row `.draggable` (the note's `kore://` link plus its markdown), give `FolderRows` (`UI/FolderPages.swift:67-94`) a `.dropDestination` that calls the existing `store.move`, and highlight the target with `Tokens.borderFocus` (design.md "Drop target highlight"), not the skill's dashed accent border. Haptics `lift`/`snap`/`drop` per the table.
   - Size: medium, 3 files, ~120 lines. The gesture conflicts with the row's horizontal swipe (`Components.swift:201`) need testing.
   - **not cheap**

8. **One search field on iPhone: SearchPill**
   - Skill: search must be prominent and look the same wherever it appears.
   - Today: CLAUDE.md says iPhone search fields are `SearchPill` (`UI/SearchPill.swift`), but 8 pickers use the system `.searchable` drawer instead: `UI/FolderPicker.swift:37`, `UI/NoteProperties.swift:493`, `UI/ChatScreen.swift:1487`, `UI/ChatFocus.swift:45`, `UI/BlockSelection.swift:1293`, `UI/NoteList.swift:1408`, `UI/NoteTypeHeader.swift:429`, `UI/Settings.swift:308`.
   - Change: swap each for a `SearchPill` pinned at the top of the sheet, focused on open where the Tauri drawer does that. Settings may keep the system drawer if Tauri's settings search looks that way; check first.
   - Size: medium, 8 files, ~15 lines each.
   - **cheap** per sheet. **not cheap** as a set (8 sheets to screenshot in light and dark).

## Skill rules that do not apply on iPhone, or conflict with Kore

- **Traffic lights, a 50px drag zone, window chrome, a menu bar app, quick-access windows.** These are macOS window concepts with no iPhone equivalent. They are relevant only to the native Mac target.
- **Sidebar of 200-260px and a right slide-out preview panel.** iPhone uses a navigation stack, the floating tab bar and sheets. The skill's preview-panel idea already exists as the context-menu `NotePreview`.
- **macOS type scale (13px body, 11px caption) and SF Pro.** Kore uses Inter with its own iPhone roles (17 body, 12 meta). The skill's sizes would break the 44pt targets and Dynamic Type.
- **Its palette and system blue (#007AFF, #1C1C1E...).** Kore uses tokens only, with one user-selectable accent. `pnpm lint:colors` rejects hex outside `design-system/tokens/`.
- **Eight-colour system accents for categories.** This conflicts with "one accent, state as tone". Status inks mean one thing each and are never category colours.
- **0.5px borders and dividers between rows.** Kore rule: no divider lines between rows, separate with space or surface tone. The existing `Divider()` calls are menu separators only, so they are fine.
- **Cubic-bezier easings with overshoot, 150/250/400ms durations.** The native apps use the three Kore springs and a fade (design.md Motion). No new curves.
- **Dashed accent border on drop zones.** Kore uses `--border-focus` as the drop-target highlight.
- **A command palette as a centered modal with blur.** On iPhone global search is a sheet reached by pull-down and ⌘K (change 6). Adding a visible search button would be a parity change on Tauri first, not a native-only one.
- **A ring on focused text fields.** design.md explicitly departs from this: in a text field the caret is the only focus indicator.
- **Onboarding that teaches shortcuts by doing.** It fits a keyboard-first Mac utility. An iPhone notes app's onboarding is about the vault and iCloud (`UI/Onboarding.swift`).
# Apple skills applied to Kore Native iPhone

Source: https://github.com/rshankras/claude-code-apple-skills (ios/ui-review, ios/navigation-patterns, swiftui/text-editing, performance/swiftui-debugging, performance/profiling, design/liquid-glass, design/animation-patterns, ios/accessibility-audit, testing/flow-walkthrough). On any conflict, Kore's design system (CLAUDE.md "Design system", docs/design.md, bench/spec/kore-native-design-system.md) and parity with Tauri win.

Paths are relative to `apps/ios-native/`. Read-only pass: nothing was built or run.

## Findings

1. **No automated accessibility audit anywhere** (accessibility-audit)
   - Today: none of the 49 UI test files calls `performAccessibilityAudit`. `KoreNativeUITests/TouchTargetTests.swift:28-35` measures 44pt by hand on four surfaces only.
   - Change: in the screen tests that already exist (DesignShotsTests, SettingsShotsTests, SyncTests, SearchTests, NotePageTests, PropertiesFoldTests), call `try app.performAccessibilityAudit(for: [.contrast, .hitRegion, .sufficientElementDescription, .elementDetection, .trait])` once per screen state, with `continueAfterFailure = true`. Accept known issues one at a time in the issue handler, never by dropping a whole audit type. Add `.dynamicType` and `.textClipped` once findings 2 and 3 land.
   - Size: small, about 6 test files, about 40 lines. **Cheap.**

2. **Fixed type sizes on the screens Mario uses most for properties and sharing** (ui-review fonts, accessibility-audit Dynamic Type pass)
   - Today: `.font(.inter(N))` is a fixed size (`UI/Theme.swift:205-208`), and there are 221 of them. Most main screens already use the scaling roles (`.kore(.row)` and the rest): TodayScreen, NoteList, NotesHome, Settings and SyncPage have 0 fixed sizes. The ones left behind:
     - `UI/NoteProperties.swift`: 21 fixed sizes, 0 roles (`:26`, `:37`, `:41`, `:55`, `:130`)
     - the share extension: 13 (`KoreShare/ShareViewController.swift:390`, `:401`, `:467-468`; `ShareDestination.swift:48`, `:76`, `:88`; `ShareHow.swift:23`)
     - `UI/GlobalSearch.swift:51` and `:195`
     - also MonthZoom (9), CanvasScreen (16), BlockSelection (12), NoteCardPreview (11)
   - Change: map each one to its role from `bench/spec/kore-native-design-system.md` section 1 (16 medium is `.row, .medium`, 13 is `.secondary` or `.meta`). Then delete `Font.inter` so it cannot come back.
   - Size: first pass is NoteProperties, share and search, 6 files and about 40 lines: **cheap**. All of it is about 20 files and 220 mechanical lines: medium.

3. **SwiftUI chrome does not follow a Text Size change while the app is open** (ui-review Dynamic Type)
   - Today: `Font.kore` (`Design/KoreComponents.swift:28-45`) works out the size once, when the body runs, from `UIFontMetrics`. No SwiftUI view reads `dynamicTypeSize`, so after a Text Size change from Control Center the chrome keeps the old size until each view happens to redraw. The editor handles this correctly (`UI/NoteEditor.swift:424-430`).
   - Change: build the role font with `Font.custom(<Inter face>, size: spec.size, relativeTo: <SwiftUI text style of role.textStyle>)` so SwiftUI scales it live. Keep the current 2x cap with `.dynamicTypeSize(...DynamicTypeSize.accessibility3)` on the root.
   - Verify: change Text Size while Notes home is open.
   - Size: small, 1 to 2 files, about 20 lines. **Cheap.**

4. **Editor menus, folded headings and link cards ignore Dynamic Type** (ui-review fonts, text-editing "Dynamic Type supported")
   - Today: these use `Tokens.inter(<fixed>)`:
     - `UI/SlashMenu.swift:91`
     - `UI/FormatBar.swift:262` and `:265`
     - `UI/HeadingFolds.swift:161-162` and `:187`
     - `UI/MediaEmbeds.swift:151`, `UI/NoteEditorEmbeds.swift:363`, `UI/InlinePlayer.swift:49`
     - `UI/LinkCards.swift:76-300`, about 20 sizes
     - `UI/MarkdownStyler.swift:1075` draws the link snapshot comment at 9pt
   - Change: use `Tokens.role(.row / .secondary / .meta)`, which already scales and is capped.
   - Size: medium, 8 files, about 35 lines. The slash menu, format bar and heading folds are **cheap**. Link cards are **not cheap**: they are drawn as pictures and their heights are measured, so the measuring has to follow the new sizes.

5. **VoiceOver reads the hidden Markdown, not the page** (accessibility-audit, Inspector "text invisible to VoiceOver")
   - Today: the styler hides markup with a 0.01pt clear font (`UI/MarkdownStyler.swift:119-123`). Link cards are drawn over a hidden line (`:1071-1072`, `UI/LinkCards.swift:211`). The text view exposes the stored text as it is, and NoteTextView has no accessibility override. So VoiceOver speaks `**`, `[[`, `- [ ]`, raw URLs and the `<!-- -->` snapshot, never a card's title.
   - Change: NoteTextView gives VoiceOver the visible text line by line, with markup stripped, link cards read as "Link, <title>" and tasks as "checkbox, done". Check against Tauri with VoiceOver first: that is the parity target.
   - Size: large, 2 to 3 files, about 150 lines, plus mapping VoiceOver's cursor back to positions in the text. **Not cheap.**

6. **Motion is not Kore's three springs and a fade** (animation-patterns, docs/design.md Motion)
   - Today: there are 143 hand-written animations (`.spring(duration:bounce:)`, `.snappy`, `.smooth(duration:)`, `.easeOut(duration:)`) and only 6 uses of `koreSnappy`, `koreSmooth`, `koreBouncy` and `koreFade` (`Design/KoreMotion.swift`). Examples:
     - `UI/ChatScreen.swift:538`, `:567`, `:658` (bounce 0.26 to 0.3)
     - `UI/NoteEditor.swift:151` and `:171`
     - `UI/TodayScreen.swift:68`, `:74`, `:76`, which handle Reduce Motion by hand
   - Two looping pulses ignore Reduce Motion: `UI/ChatReplyViews.swift:38` and `UI/ChatScreen.swift:968` (ThinkingDots). ThinkingGlow handles it correctly at `UI/Motion.swift:35`.
   - Change: switch every site to the tokens with `.reduced(reduceMotion)`. Add a grep rule to the lint for raw springs under `apps/ios-native`, the same idea as `lint:colors`.
   - Size: the two loops are 2 files and 6 lines, **cheap**. The full sweep is about 40 files and 150 lines: cheap per line, but wide.

7. **Glass used on page content, and glass in shapes the spec does not allow** (liquid-glass "navigation layer only", Kore spec section 8)
   - Today, buttons inside the Sync page content use glass:
     - `UI/SyncPage.swift:189` and `:199`, with accent and destructive tints
     - `:756` (`.glassProminent`), `:765`, `:916`
   - Rectangles of glass with hand-typed radii, where the spec allows only capsules and circles:
     - `UI/ChatAdd.swift:58` (26)
     - `UI/Components.swift:96`
     - `UI/CloudVersionsScreens.swift:215`
     - `UI/WhatsNew.swift:164`
     - `UI/ChatScreen.swift:497`
   - Change: in-page buttons become `KorePill`, with the primary one as `accentFill`, as the spec section 7 says. Floating glass becomes a capsule, or a `ConcentricRectangle` where it sits inside a sheet.
   - Size: small to medium, 6 files, about 25 lines. SyncPage alone is **cheap**.

8. **Sheets paint over the system glass** (liquid-glass Sheets, Kore spec section 8 "sheets (system glass)")
   - Today: 9 sheets set `.presentationBackground` by hand:
     - `UI/TodayScreen.swift:421`, `UI/Shell.swift:319`, `UI/OutlineRail.swift:191`
     - `UI/ChatScreen.swift:1357`, `UI/NoteProperties.swift:91`
     - `UI/BlockSelection.swift:1096` and `:1229`
     - `UI/NoteAboutSheet.swift:37`, `UI/WhatsNew.swift:38`
   - Change: remove them, then screenshot each sheet in light and dark next to the Tauri drawer. If Mario wants a solid fill, record that in the spec instead.
   - Size: small, 8 files, 9 lines. **Cheap** to try, needs Mario's look.

9. **Whole-vault work inside view bodies** (swiftui-debugging "work in body", "filter in the data")
   - `UI/NoteTypeHeader.swift:189` calls `store.notes(ofType:).count`. That filters every note for every type pill on each header redraw, and makes the header of every note depend on the whole notes array. The cached `noteCount(ofType:)` built for exactly this already exists (`Vault/VaultPins.swift:122-124`).
   - `UI/TasksScreen.swift:406-409` creates a `DateFormatter` on every call, and the body calls it twice per group (`:110`, `:134`). `TaskDates.iso` is already used at `:371`.
   - `UI/GlobalSearch.swift:190` filters `store.notes` twice on every body run while the field is empty.
   - Change: the two one-line swaps; for search, keep the pinned-first list in the store.
   - Size: small, 3 files, about 10 lines. **Cheap.**

10. **Swipe rows: no pressed state, and the swipe actions are hidden from VoiceOver** (ui-review states, accessibility-audit custom actions)
    - Today: swipe rows use `onTapGesture` plus the button trait (`UI/Components.swift:223-230`). Only rows without swipe get `RowPressStyle` (`:233`), so a note row in a list shows no pressed tone, against the States table in docs/design.md. Pin, Move and Delete live behind the swipe and the context menu only.
    - Change: add `.accessibilityAction(named: "Pin" / "Move" / "Delete")`; the same pattern is already used at `UI/NoteTypeHeader.swift:155`. Add the pressed tone, `surfaceActive`, through a gesture state that gives way to the drag.
    - Size: small, 1 file, about 20 lines. The actions are **cheap**; the pressed tone needs a feel check.

11. **No spoken status, and Smart Invert flips photos** (accessibility-audit "dynamic content announcements", Dark Interface pass)
    - Today: there is no `AccessibilityNotification.Announcement` or `UIAccessibility.post` anywhere. A sync failure, the share extension's Saved state (`KoreShare/ShareViewController.swift:434` only changes the label) and the result of a move or delete are silent for VoiceOver. Nothing sets `accessibilityIgnoresInvertColors`, so Smart Invert inverts photos, PDFs and card images: `KoreShare/ShareFiles.swift:168`, `UI/ChatScreen.swift:433`, `UI/EditorImages.swift`.
    - Change: announce on save, sync failure and paused deletions. Set ignore-invert on image views.
    - Size: small, about 6 files, about 15 lines. **Cheap.**

12. **Performance is proven only on the simulator, with no field data** (profiling "profile on device", MetricKit; hitches)
    - Today: the perf budgets are simulator Release numbers (`bench/perf-budgets.json:2`). There is no `MXMetricManager` subscriber. Stalls are measured as maximum and dropped-frame counts, not as hitch time ratio.
    - Change:
      - subscribe to MetricKit when the app starts and show the last payload (hang rate, scroll hitch ratio, peak memory) in `UI/PerfSheet.swift`;
      - before each TestFlight, run the typing and scroll legs once on a real iPhone with the Animation Hitches template, target under 5 ms/s;
      - leave the editor's forced layouts (`UI/NoteChrome.swift:888-890`, `:929-948`, `UI/NoteEditor.swift:408`) alone unless a hitch trace points at them.
    - Size: small to medium, 2 files, about 60 lines. **Cheap.**

## How to use these skills from now on

- **Every iPhone UI change:**
  - Run ui-review's checklist and audit before showing it:
    - fonts are `.kore(role)`, never `.inter(N)`
    - 44pt targets
    - a label on every icon-only control
    - pressed, selected, disabled and empty states
  - Run the accessibility audit test for the touched screen (finding 1).
  - Screenshot light, dark and the largest accessibility text size.
  - docs/design.md has the last word.
- **Animation changes:** use animation-patterns' checklist for two things only, the Reduce Motion fallback and interruptibility. The values always come from `koreSnappy`, `koreSmooth`, `koreBouncy` and `koreFade`.
- **Glass:** liquid-glass's General checklist, filtered through spec section 8: floating layer only, neutral, capsule or circle, one primary.
- **New sheet or push:** check navigation-patterns' common-mistakes list:
  - one stack per sheet
  - a pushed view never wraps its own `NavigationStack` (today none does)
  - each value type registered once per stack
- **Editor or list performance work:**
  - swiftui-debugging's checklist (nothing filters `store.notes` in a body; no formatter built in a body);
  - profiling and hitches when the perf gate regresses, re-measuring on a device before calling it fixed.
- **Rows in `bench/parity-flows.md`:** use flow-walkthrough.
  - Layer 1 (static, no build): for every iPhone row marked ✗, ½ or ?, check the screens and their way back for dead ends, missing edit paths and nested stacks (for example "Notes that need review", "Join with a link already used").
  - Layer 2: give each row's "Tested" cell a UI test that taps through the Tauri flow with a screenshot attached per step, in the same way as TourTests. Add one unseeded pass so empty states get seen.
  - Layer 3: a short "where did you hesitate" script for Mario on findability rows, such as the Properties panel and Space used.
  - Add one VoiceOver and one largest-text pass per core flow: write today, open a note, edit a property, search, share, sync status.

## Advice that does not fit Kore

- **text-editing's `TextEditor(text:selection:)` with `AttributedString`:** Kore stores Markdown on disk and styles it live in a TextKit 2 UITextView. Changing the editor would break the Markdown round-trip and parity with Tauri. Only its Dynamic Type and accessibility checks apply.
- **navigation-patterns' TabView, `.tabBarMinimizeBehavior`, `tabViewBottomAccessory` and NavigationSplitView for iPhone:** Kore draws its own tab bar over tab stacks that stay alive (`App/KoreNativeApp.swift:494-515`) to match Tauri's tab bar and keep each tab's place.
- **ui-review's system colors (`Color(.systemBackground)`, `.systemRed`) and system text styles:** Kore uses its own tokens and Inter. Tokens win. Its Dynamic Type rule still applies through the roles.
- **ui-review's search pattern (search field in the bottom toolbar, `ContentUnavailableView.search`, recent searches on focus):** Kore's search pill and EmptyState follow Tauri. Adopt only what Tauri has.
- **liquid-glass's tinted glass, `.glassProminent` primaries and the Clear variant:** Kore's glass is neutral, and the + stays solid ink.
- **animation-patterns' bouncy presets, PhaseAnimator, KeyframeAnimator, SF Symbol effects, mesh gradients and shaders:** Kore has three springs and a fade, and its own icon set instead of SF Symbols.
- **hitches' "never call `layoutIfNeeded`":** the editor's forced layouts deliberately settle TextKit 2 before it measures the caret or a place on the page. Change them only on evidence from a trace.
- **flow-walkthrough's `PLAN.md <flows>` and `.planning/WALKTHROUGH.md`:** Kore already has its flow list in `bench/parity-flows.md` and its state in `docs/STATE.md`. Do not add a second list.
- **accessibility-audit's Nutrition Label declaration:** not before findings 1 to 5 land and pass. Declare only what holds for every core flow.
