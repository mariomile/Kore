# Kore Native vs Tauri: parity flow by flow

Mario, 2026-12-17: "la parità deve essere totale su tutta la piattaforma".
Tauri is the spec. Every row is a flow a person runs in Tauri, start to end,
not a screen. A Native DMG or TestFlight build ships only when no row it
covers is ✗, and "Tested" says how the row was checked on the real flow
(CI shot, unit test, a real Kore Cloud, by hand). One list for both Native
apps: the Mac thread keeps the Mac column, the iPhone thread the iPhone one.

Marks: ✓ same as Tauri · ½ partly (the note says what is missing) ·
✗ missing · ? not checked yet · n/a not on that platform in Tauri either.

Source of the Tauri rows: `apps/desktop/src/components/settings/sections.ts`
and each section's controls (legends and labels), `routing/route.ts`, and
the editor audit `bench/spec/editor-audit-2026-12-16/`.

## Sync

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Status at a glance | Sync overview: state, last sync, notes in sync, method tiles | ✓ | ✓ SyncPage hero, Sync with tiles, devices; iCloud tile reads "Off with Kore Cloud" (Tauri: "Apple only") and tiles open sheets, Tauri scrolls to GitHub | CI shot; UI SyncTests.testSyncPageOpens; SyncRowTests |
| Set up Kore Cloud from zero | Set up Kore Cloud opens Cloudflare's token page (permissions filled), paste token, Kore deploys the Worker, creates the database, uploads notes with a progress bar, keeps the token in the keychain | ½ KoreCloudSetupField: token page, Cloudflare provision (D1, KV, R2, Worker, workers.dev), owner entry in Kore's keychain slot, then this Mac joins and its sync uploads the notes (no upload bar: Sync shows notes in sync); needs a real Cloudflare test | n/a (iPhone pairs) | KoreCloudSetupTests (token page, upload body, key) |
| Join the Kore Cloud this Mac already has | (Tauri is the owner) | ½ one click via Kore's keychain entry, 86972622; needs a real Kore Cloud test | n/a | |
| Join with a pairing link | Paste or scan `kore://pair` | ✓ | ✓ in-app QR scan and paste field, accepts kore:// and korenative:// | PairingFlowTests.testEveryFormOfThePairingLinkParses, testPairPullAndDisconnectLeavesTheDeviceList; UI SyncTests.testConnectSyncDisconnect |
| Add a device (QR) | Add iPhone: a QR code and Copy link, code valid ten minutes | ½ AddDeviceDialog on the Mac with the owner key: QR, Copy link, until-time, "<name> is connected" when it joins; needs a real test | n/a (Tauri iPhone: "Add an iPhone from Kore on your Mac") |  |
| Devices list | Every device with kind and last seen; remove one | ½ ••• Disconnect on other devices (owner key only, as Tauri); needs a real test | ½ list and Seen ago ✓; no remove (Tauri iPhone has none either); refreshes every 30 s and after a sync, not on focus | PairingFlowTests.testPairPullAndDisconnectLeavesTheDeviceList |
| Space used | Meter of database and PDFs and images | ✓ Notes/History/Trash split, PDFs and images bar, plan line, daily-limit line, binary MB/GB (CloudDevices now decodes parts, plan, files) | ½ one bar, MB only; missing Notes/History/Trash split, PDFs and images meter, plan line, GB units (CloudDevices decodes only usedBytes, limitBytes) |  |
| Update the Worker | "A newer Kore Cloud is ready": paste the token again, then it updates itself | ½ KoreCloudOwnerRows: updates itself with the kept token, asks for it when none; Update service; Forget on this Mac; connector address with Copy; needs a real test | n/a | KoreCloudSetupTests.testUpdateKeepsTheSecretOnTheWorker |
| Forget on this device | Forget on this Mac, notes stay | ✓ (Disconnect) | ✓ Disconnect this iPhone (Tauri iPhone has no such row; Native extra) | PairingFlowTests.testDisconnectOnAnOlderWorkerStillForgetsHere, testDisconnectWithNoWorkerIsQuick |
| Paused deletions | Notes that would be deleted, listed, Delete them anyway | ½ list for this Mac's own deletions (name, folder, Show all); Kore Cloud's incoming pause has no paths in the shared engine yet | ✓ hero lists up to 8 paths, Delete them anyway | UI SyncTests.testPausedDeletions; DeletionHoldTests; SyncSafetyTests.testAYesDeletesOnlyTheNotesShown |
| Notes that need review | Conflicted notes listed with links | ? | ✓ listed on Settings, Sync, under Needs review, a tap opens the note; the sync button says Needs review until they are settled (0.3.28, checked by hand) | ConflictMarkersTests, VaultIndexTests, SyncRowTests |
| Versions of a note | Kore Cloud versions in the rail, preview, restore | ✓ | ✓ ••• menu, Versions sheet, preview, Back to current, Restore (CloudVersionsScreens) | CI shot; no iPhone test |
| Note actions in the rail | Note actions on every note and day (also a day not written yet): Pin, Lock, Share with private link (secret gist, `gist:` frontmatter), Export as HTML, Show who wrote each line, Move to Trash on notes; Versions under them ("No versions yet") | ✓ ContextRail NoteActions + App/NoteGist.swift | ½ Export as HTML and Remove icon checked by hand; Lock, the private link and who wrote each line only by tests, against a stand-in GitHub and Kore Cloud: ••• menu on notes has Pin, Lock, Share with private link (then Published URL: open, copy, update, unpublish), Export as HTML (own page layout in the app's colours, not Tauri's stylesheet), Show who wrote each line (from Kore Cloud's versions, only with Kore Cloud; no Git on iPhone; no agent name shown), Delete. Daily pages have no ••• menu. Tauri's own iPhone menu has none of the last three | PrivateLinkTests, NotePageExportTests, LineAgentsTests |
| Recently deleted | List, restore | ✓ | ✓ row in Notes home, round restore button | CI shot; no iPhone test |
| GitHub sync | Connect GitHub (token, existing or new repository), sync, conflicts | ½ Mac has git backup, no GitHub connect dialog | ✓ Connect GitHub sheet (device flow or token), rows Repository, Status, Sync now, Delete files anyway, Disconnect; no "Needs review" count | UI VaultTests.testOpenFromGitHub (open from GitHub only) |
| iCloud Drive | Off with Kore Cloud (Mario 2026-12-13) | ✓ | ✓ off with Kore Cloud, vault moves to this iPhone; iCloud section with Check now | VaultSwitchSyncTests.testKoreCloudPausesOnAnICloudVaultAndSyncsOneOnThisIPhone; UI VaultTests.testICloudFirstRun |
| Backup | Export and restore zip | ✓ | ? | |
| Join consent text | Says notes live on the iPhone outside iCloud Drive, "This replaces the Kore Cloud this iPhone syncs with now", Kore Cloud's version is kept and the copy goes to trash | ? | ½ footer has the keep/trash/private line; no "replaces" or outside-iCloud sentence |  |
| Join with a link already used | Drawer says already connected, nothing to do | ? | ✓ same Kore Cloud: already connected, nothing to do; another one asks, then takes over (0.3.28, checked by hand) | PairingFlowTests (the takeover) |
| Move notes to this iPhone | Button when the vault is in iCloud Drive; Kore Cloud fills the new vault | ? | ✓ hero button, VaultSession.moveCloudToDevice | VaultSwitchSyncTests.testKoreCloudPausesOnAnICloudVaultAndSyncsOneOnThisIPhone (state, not the button) |
| Sync pill | Round button above the tab bar only for GitHub backup states; Kore Cloud cycles never show it | ? | ½ shows Kore Cloud and GitHub, sits in the tab bar; foreground pass now quiet and pill waits 1 s before Syncing: fix in c6b33ad19, untested | no |
| Foreground resume | No forced pass; live channel and poll keep going | ? | ½ resume() forced a full visible pass: now quiet, fix in c6b33ad19, untested | no |
| Remote changes arrive | Push 300 ms after typing, live channel, poll 3 s / 30 s | ? | ✓ same constants (KoreCloudSync) | SyncSpeedTests.testAnEditSendsOnlyItselfAndPullsNothing |
| Whole-vault compare | One reconcile at start, then the file watcher names paths | ? | ½ no watcher on iOS: full compare every 30 s and on resume | SyncSpeedTests (scan false vs full) |
| Preparing notes | Pill "Preparing notes… N of M" only on a first index of 100+ files | ? | ½ same label and thresholds; the launch now shows the stored list at once and shows it only on a vault's first listing: fix in c6b33ad19, untested | FirstReadTests.testShownOnlyForABigReadThatReallyRead, testTicksArePacedButStartEndAndTotalGoAtOnce |
| Sync step detail | Getting ready, Saving, Downloading, Applying, Uploading, "since 08:41" | ? | ✓ Getting ready, Downloading, Applying, Uploading, with the time, for GitHub; Saving is a git commit, which Native has not (0.3.28) | SyncRowTests |
| Offline and back online | Online event runs a cycle | ? | ½ backoff 3 s to 5 min, no reachability trigger |  |
| Sync now | Not on the iPhone for Kore Cloud | ? | ½ Native has Sync now and Notes in sync (extra) |  |
| Background sync | Last flush as the app leaves; no wake | ? | ½ flush ✓; BGTask wake is Native extra, never deletes | BackgroundSyncTests |
| Attachments over sync | PDFs and images up to 95 MB, notes first | ? | ✓ CloudFileSyncEngine | CloudFileSyncTests |
| Private notes and conflicts | Private never sent; merge or keep both inline | ? | ✓ NoteMerge, ConflictMarkers | SyncSafetyTests.testAPrivateNoteKeepsAnEditFromKoreCloudInlineAndNeverSendsIt, testTextsTheMergeRefusesKeepBothInline |

## AI in Kore

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Who answers | Pick a provider, add one (provider, model id, key) | ? model id field | ✓ providers list, Add AI provider, keychain | UI AIFlowTests; AITests |
| How it works | Changes notes for you, instructions | ✓ | ✓ instructions Default/Custom | no iPhone test |
| Prompts | Saved prompts | ✓ | ✓ | no iPhone test |
| Tools (MCP) | Let Kore chat use your MCP servers; add by server name, command or URL, transport | ½ no add form | n/a (not in the Tauri iPhone settings) |  |
| Personalities | List, edit | ✓ | ? | |
| Automations | List, edit, frequency, last run | ✓ | ✓ AutomationsSettings | SettingsParityTests.testRoutinesRoundTripInKoresDocumentShape, testTheDraftBuildsAndEditsRoutines |
| Voice memos | Transcription model, auto-format | ? auto-format | ✓ not compared option by option | no iPhone test |

## Connect Agents

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Add Kore to an agent | Claude, ChatGPT, Grok steps; copy JSON, instructions, key, Claude Code command | ? copy buttons | ? | |
| Remote access | Token, URL, setup prompt; block writes from remote agents | ✓ Connect Agents > Advanced, `kore mcp --http` + Funnel | n/a (Advanced, macOS only in Tauri) |  |
| What the new agent may do | Read only or write, per agent | ✓ read-only / proposes / writes per key | n/a (macOS only in Tauri) |  |
| Repository access | GitHub repository URL for agents | ✓ from the vault's origin | n/a (Advanced, macOS only in Tauri) |  |
| Agent skills | Install Kore's skills | ✓ same files as skill.rs, AgentAccessTests | n/a (Advanced, macOS only in Tauri) |  |
| Memory (cyber-brain) | Memory kit field | ? | ? | |
| What they know about you | Agent knowledge page | ✓ | ✓ Memory page | UI AgentsTests.testAgentsAndMemory |

## Connected apps

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Granola | Connect, folder, frequency, heading, link in daily note | ½ no frequency, heading, link options | ½ connect and sync ✓; folder, frequency, heading, link options not compared | UI AgentsTests.testConnectedApps |
| Readwise | Connect, same options | Kore Cloud syncs it (token in Connected apps) | same row, same Worker | UI ReadwiseCloudTests, Mac ReadwiseFlowUITests |
| Calendar events | Today's meetings in Daily | ✓ | ½ DayEvents ✓; setting worded differently from Tauri's "Show today's meetings" | no iPhone test |
| Contacts | People from Contacts | ✓ Connected apps > Calendar & contacts, `[[` rows | ✓ ContactSuggestions | ContactSuggestionsTests |

## Appearance

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Theme, color scheme, accent | Presets | ✓ | ✓ | UI SettingsShotsTests (shots only) |
| Custom accent color | Picker | ✓ swatch + ColorPicker, Tauri deriveAccentTokens | ? | |
| Corners, density, text size, font | | ✓ | ✓ theme, accent, text size, font, line spacing, corners, haptics | UI SettingsShotsTests (shots only) |
| Glass intensity | Slider | ✓ subtle/regular/strong veil | n/a (not in the Tauri iPhone Appearance group) |  |
| Tabs in sidebar | | ? | n/a |  |

## Writing

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Editor | Markdown syntax, font, line spacing, full-width notes, spell check, smooth caret, start with a bullet, bullet after a heading, show who wrote each line | ½ smooth caret missing; others ? | ✓ toggles Start with a bullet, Bullet after a heading, Smooth caret, Autocorrect, Check spelling | UI WritingTests.testStartWithBullet, testBulletAfterHeading |
| Date & time | Date format, start week on, time format | ✓ | ✓ | SettingsParityTests.testDateLabelsAsDatesTs, testTimeFollowsTheSetting, testWeekStartSetsTheCalendarsFirstWeekday |
| Daily notes | Folder, file name, heading | ✓ | ✓ folder and file name; heading not checked | SettingsParityTests.testTheDateFormatReachesTheTemplateDate |
| Note templates | Templates folder, list, template name | ✓ | ✓ | NoteTemplatesTests; SettingsParityTests.testTheTemplatesFolderFollowsTheVaultsObsidianSetting |
| Tasks | Due-task reminders | ? | ✓ due reminders | SettingsParityTests.testTaskRemindersFollowTheSetting |
| Links | Link looks | ✓ | ✓ YouTube, X, other | LinkLooksTests; UI LinkLookTests |
| Pasted links & files | Save pasted links, images, PDFs, other files; keep the page text | ✓ PastedResources: same `notes/resource-<hash>.md` cards and `tags/<kind>.md` types as Tauri, sources per note, private notes never fetched; files pasted or dropped from Finder are saved and linked (were only pictures) | n/a (not in the Tauri iPhone settings) | PastedResourcesTests; PasteTests.testAFileFromFinderIsSavedUnderItsNameAndLinked |
| Browser | Open links in the in-app browser, search engine | ½ BrowserPage: one shared session, Back, Forward, Reload, address bar that searches (DuckDuckGo, Google, Bing), Clip puts the page’s link in today’s note (Tauri’s clip also keeps the page text), Open in default browser; links in notes, chat and embeds open there, Option-click the other way | n/a (not in the Tauri iPhone settings) | BrowserTests |
| Quick Entry | Shortcut | ✓ | n/a | |

## Vault

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Search | Rebuild index | ✓ | ? | |
| Semantic search | On or off, model download with progress, excluded folders | ✓ Apple model (no download), excluded folders in .kore.json, ⌘K | ? | |
| OCR assets | Describe PDFs and images, automatically for new ones | ✓ Vision on device, same .kore.md, AssetOCRTests | ? | |
| Obsidian compatibility | | ? | ✓ VaultCompat, ObsidianImportPlan | SettingsParityTests (plan tests) |
| Convert to Kore layout | Folder mapping (daily, templates, attachments), leave out a folder, continue the vault's Git history | ½ ConvertSettings; mapping fields ? | ✓ ConvertSettings with folder mapping and leave-out | SettingsParityTests.testMovesDailiesAttachmentsAndTemplatesAndKeepsTheRest and following |
| Danger zone | Forget, delete vault (type its name) | ✓ | ✓ Delete vault, type its name | UI VaultTests.testDeviceOnlyThenDelete |

## About

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Updates | Install updates automatically, new version | ✓ | n/a (TestFlight) | |
| What's new | Changelog | ✓ | ✓ | ChangelogTests; UI WhatsNewTests |

## Pages

Tauri routes: activity, allNotes, base, browser, canvas, chat, daily, file,
graphMap, insights, library, localGraph, memory, note, notes, search,
settings, tasks, today, trash. Each needs its own rows (every action on the
page), filled in the next pass.

### iPhone page actions

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Daily: header, week strip, swipe days | Calendar strip, day carousel | ? | ✓ TodayScreen, DayPager | DayPagerTests; UI DailyHeaderTests, DailyParityTests, DailyScreenTests |
| Daily: month picker | Months as plain text, current filled | ? | ½ every month a grey pill | UI MonthZoomTests |
| Daily: On this day | Excerpt joined, cut at 3 lines | ? | ½ keeps the line break | OnThisDayCoreTests |
| Daily: heading fold chevron | Chevron after every heading | ? | ½ only on the caret's heading | no |
| Notes home, All notes, filters | Pins, folders, list/grid, tag/updated/kind filters | ? | ✓ NotesHome, NoteList, FilterSheets | UI OrganizationTests.testNotesHomeAndAllNotes; UI SearchTests.testTagSuggestionsAndFilters, testUpdatedRange |
| Sort sheet | Last updated, Last opened, Title | ? | ½ no Last opened | no |
| Folder page | Breadcrumb title, toggle in header, A to Z, peeking cards | ? | ½ Z to A, toggle on second row; peek cards ✓ | FolderPeekTests; UI FolderPagesTests |
| Folder actions and pins | Pin, rename, move, delete | ? | ✓ | UI SearchTests.testFolderActions; UI PinsTests.testFolderActionsPin |
| Type pages: layouts and view options | Table, board, calendar, timeline, gallery; filter, sort, group, fields | ? | ✓ TypeLayoutViews, TypeViewSheets | TypeViewStateTests; UI TypeLayoutsTests, TypeTableTests |
| Type page: new note and table footer | "+ New" row, lane and day new, footer count | ? | ½ not re-verified since 2026-12-11 audit | no |
| Collection embed, canvas, .base | Live embed in a note; canvas read-only; base page | ? | ½ embed ✓; canvas cards draw raw markdown | CollectionFenceTests; CanvasFileTests; BaseEngineTests |
| Note ••• menu | Bottom sheet: About, tag, icon, cover, Move, Focus, Versions, Pin, Lock, Share, Delete | ? | ½ system menu; Share only in the list long-press, not in the open note | UI NotePageTests, NoteAboutTests |
| Emoji as icons | A grid of emoji and a field for any other, for notes and types | removed too (Native Mac thread) | removed on purpose (0.3.28, Mario 2026-12-18): types choose among Kore's symbols, saved emoji still show and can be taken off | UI NotePageTests, ShellParityTests |
| Keyboard bar | Flat 44 pt row: slash, list, checklist, link (Link selection on words), tag, outdent, indent, up, down, image; Hide keyboard pinned right; only up and down repeat (formatting-toolbar.tsx) | n/a | ✓ same tools, look and repeat. Intentional difference approved by Mario on 2026-12-17 ("Tienile"): on a selection Native swaps in bold, italic, strike, code, highlight and link; Tauri keeps the line tools | EditorUIRowsBTests PCK-26; UI FormatTests |
| Focus mode | "Focus x" pill, nothing dimmed, keyboard closed | ? | ½ dims other blocks, opens keyboard | no |
| Properties panel | Collapsed pill row by default (iPhone); Mac: note-field-list, every value edited in place, "N empty" fold, Add a property | ✓ NoteProperties (glyphs, pills, note chips, calendar, wrap, fold, add to type) | ½ always expanded (kept by Mario) | UI PropertiesFoldTests; Mac CI real click on a tldr value, typed + Return reaches the file (property_edit ok) |
| Edit a property in place | Tap a value, edit it in place, typed editors | ✓ | ½ typed editors (text, number, date, choice, list, link, rating) ✓ but each opens its own page, not in place; a checkbox toggles from its row | no |
| No spell-check underline on hidden frontmatter | The collapsed frontmatter is never spell-checked | ? | ✗ spellCheckingType follows the one Editor setting for the whole text; nothing excludes the collapsed frontmatter | no |
| Link cards | Picture, description, domain, look buttons | ? | ½ compact in lists | LinkLooksTests; UI LinkLookTests, HoldLinkTests |
| Search | Pull-to-search, operators, filters, semantic, error retry | ? | ✓ GlobalSearch, SearchQuery | SearchQueryTests; UI SearchTests (testOperators, testCouldntLoadOffersTryAgain) |
| Tasks views and edit | Current/Overdue/Upcoming, projects, filters, edit sheet, archive | ? | ½ tabs Inbox, Today, Upcoming, Projects, All, Done differ in names and grouping; the rest ✓ | TaskViewTests; UI SearchTests.testTasks, testEmptyTasksOffersAddATask |
| Capture sheet | Field, Daily/Task/Note chips, mic, send | ? | ✓ CaptureSheet (plus a folder pill) | UI CaptureTests.testTypedLineLandsOnTodaysDaily, testTaskChipAddsATaskToToday, testNoteChipCreatesAndOpensANoteTitledByTheLine |
| Capture inbox | Share and Siri spool to an inbox relayed on the next foreground | ? | ½ the share sheet spools to ShareInbox (0.3.28); Siri intents write the vault directly | ShareInboxTests |
| Siri and Shortcuts | Add quick note | ? | ½ AddToTodayIntent, NewNoteIntent, record intents | no |
| Share a link | Where: Today / note / folder; How: looks by kind; remembered; full content saved | ? | ✓ Tauri's own sheet, compiled here (0.3.28) | ShareInboxTests, SourceNoteTests, LinkContentTests; UI TourTests.test08Share |
| Share an X post | Handle card "Post on X" in the sheet | ? | ✓ the same card (0.3.28) | share-compare, light and dark, on CI |
| Today widget and Live Activity | Small, medium, large; record widget; recording Live Activity with Stop | ? | ✓ plus lock-screen families and controls (extra) | no |
| Deep links | today, tasks, daily, search, note, append, checkbox, task; bad link shows a toast | ? | ½ verbs ✓; a malformed link shows nothing | PairingFlowTests (pair only) |
| Onboarding | iCloud, this device, open folder, GitHub; Kore Cloud join by link | ? | ½ choices ✓; with Kore Cloud on only "Make a vault on this iPhone" | UI VaultTests.testICloudFirstRun, testLaunchPathSkipsOnboarding |
| Split panes: free tiling | Any pane splits right or below, nested (Tauri #1035, pane-tree.ts) | ½ code in (f8233970), CI shot pending | n/a (Mac only) |  |
| Split panes: a split is a sidebar tab | Arc style; each pane one page with its own back/forward, no per-pane tab strip; layout per device | ½ code in: focused-pane history, sidebar row names the focused page + the others; layout not saved across launches yet | n/a |  |
| Split panes: making one | Drag a tab or sidebar row onto a pane edge (center/right/below preview), pane Split button, ⌥⌘\ right, ⌥⌘⇧\ down (⌘D stays Today) | ½ Split button, ⌥⌘\, ⌥⌘⇧\, Open to the Right on row menus, ⌘-click; drag onto a pane edge not yet | n/a |  |
| Split panes: new pane launcher | Search field + Today, Chat, Notes, Tasks, Graph, recent notes (pane-launcher.tsx) | ½ search + 6 picks + recent | n/a |  |
| Split panes: pane menu | Split right/down, Zoom pane ⌥⌘↩, Swap, Move to its own tab, Close ⌘W; focus to the neighbour | ½ all items | n/a |  |
| Split panes: resize | No dividers: drag the gap, double-click to equalize | ½ drag gap (240 pt minimum), double-click equalizes | n/a |  |
| Preview of a post or video | A pasted X post or YouTube link with Tauri's snapshot reads as the post (face, name, handle, date, words, photos, quote) or the video (poster, title, channel, play), under a list item at its indent | ✓ MacPostCard from the shared PostSnapshot (e812be0c) | ✓ LinkCard (no date or quote yet) | CI shot light/dark-previews.png, `previews 2` |

## Editor

Row by row in `bench/spec/editor-audit-2026-12-16/` (Mac was 39% on
2026-12-16). Since then on Mac: tables, block keys, typing rules, code
cards, paste and copy, `#` and `@`, note embeds, IME. Left: multi-block
selection, math, mermaid, find bar over hidden syntax.
