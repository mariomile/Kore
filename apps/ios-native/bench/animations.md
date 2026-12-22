# Every animation of Kore Native for iPhone

One row per motion a person sees, read from the code on 2026-12-21
(`node scripts/native-motion.mjs apps/ios-native/KoreNative --list` prints the
268 raw lines). "Test" is the name `assertSmooth` fails with; empty means there
is none yet. A SwiftUI spring turns around when touched mid-way; "no" marks
the ones that play to their end.

Durations are the tokens': snappy 0.3 s, smooth 0.4, bouncy 0.35, arrive 0.42,
leave 0.32, fade 0.15.

**Reduce Motion.** "own" means the code asks for it. "-" means the spring
still plays: on the Mac every token turns into the fade by itself
(`MacTokens`), here each call has to say `.reduced(…)` and most do not.

## Shell and Daily

| Motion | Where | Time | What moves | Turns around | Reduce Motion | Test |
| --- | --- | --- | --- | --- | --- | --- |
| Tab press, slide along the bar | Shell, TabHold | snappy | selection position | yes | own | Tab press; Slide along the tab bar |
| Tab menu under a hold | TabHold | snappy | scale, opacity | yes | own | |
| Bar steps aside while reading | BarVisibility | smooth | position | yes | - | |
| Chat grows from the bar's button | KoreNativeApp | system | zoom | yes | system | |
| Recording pill replaces the bar | Shell, AudioMemoPanel | snappy | scale, opacity | yes | - | |
| Swipe to another day | DayPager | 0.35 | position | yes | - | Swipe to another day |
| Day picked in the week strip | TodayScreen | snappy | ring position | yes | own | |
| Strip turns to another week | TodayScreen, DayDrop | snappy, smooth | position | yes | - | |
| Pinch out to the month, and back | TodayScreen, MonthZoom | smooth | scale, opacity | yes | own | Pinch out to the month; Month closes |
| Another month, another year | MonthZoom, TodayScreen | snappy | digits, opacity | yes | - | |
| "Moved to" pill after a drop on a day | TodayScreen | smooth | position, opacity | yes | - | |
| Mentions and On this day fold | BacklinkGroups, OnThisDayFooter | snappy | height, opacity | yes | - | |

## Notes, types, tasks

| Motion | Where | Time | What moves | Turns around | Reduce Motion | Test |
| --- | --- | --- | --- | --- | --- | --- |
| Row slides open and shut | Components (swipe row) | snappy | position | yes | - | Note row slides open |
| Note opens out of its card | NoteList | system | zoom | yes | system | |
| List, folder, segment or layout changes | NoteList | snappy | rows' position, opacity | yes | - | |
| Section folds on Notes home | NotesHome | snappy | height, opacity | yes | - | |
| Edit pins: handles in, a pin moves | NotesHome | snappy | position, opacity | yes | - | |
| Archived canvases fold | CanvasesScreen | snappy | height | yes | - | |
| Type page changes view | TypeTable | snappy | opacity | yes | - | |
| Frozen column's edge | TypeTable | fade | opacity | yes | - | |
| Timeline scrolls to today | TypeLayoutViews | snappy | scroll position | yes | - | |
| Task ticked, leaves the list | TasksScreen | snappy, smooth | scale, opacity, row position | yes | partly | |
| Undo pill after a tick | TasksScreen | snappy | position, opacity | yes | - | |
| Task sheet: date, time, repeat open | TasksScreen | snappy | height, opacity | yes | - | |
| Tasks view changes | TasksScreen | snappy | pill, rows | yes | - | |
| Segmented control's thumb | KoreComponents | snappy | position | yes | - | |
| Type editor: advanced, more kinds | TypeEditor | snappy | height | yes | - | |

## A note

| Motion | Where | Time | What moves | Turns around | Reduce Motion | Test |
| --- | --- | --- | --- | --- | --- | --- |
| Caret glides and blinks | SmoothCaret | 0.11 | frame, opacity | yes | own | |
| Title fades into the header on scroll | NoteEditor | 0.08 | opacity, position | yes | own | |
| Properties fold | NoteTypeHeader | smooth | height | yes | own | |
| Block lifts, rows make room, block lands | BlockDrag | 0.2 to 0.35 | scale, position, **shadow** | no | own (scale only) | |
| Block flies onto a day | BlockDrag, DayDrop | 0.28 | position, scale | no | own | |
| Block menu under a hold | BlockHoldMenu | 0.32, 0.25 | scale, opacity, blur view's opacity | no | own | |
| Block slides to indent or select | BlockSelection | 0.35 | position | no | own | |
| Selected blocks' cards, action bar | BlockSelection | base, 0.3 | opacity, digits | cards no, bar yes | bar own, cards fade only | |
| Slash menu in and out | NoteEditorSlash | 0.32, 0.12 | scale, opacity | no | own | |
| Slash row lit | SlashMenu | 0.08, 0.2 | opacity | yes | fade only | |
| Format bar changes its buttons | FormatBar | 0.15 | cross-dissolve | no | own | |
| Outline rail follows, opens, closes | OutlineRail | fade, arrive, leave | scale, opacity | no | own | |
| Link lens under a hold | HoldLink | 0.32, 0.18 | scale, opacity | no | own | |
| Embed preview card | NoteEditorEmbeds | 0.3, 0.15 | scale, opacity | no | - | |
| Picture goes back after a pull | EditorImages | 0.35 | position | no | - | |
| Video leaves for the corner | InlinePlayer | 0.32 | **frame** of the player | no | own | |
| Focus mode, versions, clash banner | NoteEditor, FocusMode, Components | snappy | opacity, position | yes | partly | |
| Cover arrives | NoteAppearance | smooth | opacity | yes | - | |
| Agent's words sweep in | AgentLiveMarks | 0.3 to 1.6 | width of a wash, opacity | no | own | |
| Found line's wash fades | NoteEditorFile | 0.6 | opacity | no | fade only | |

## Chat

| Motion | Where | Time | What moves | Turns around | Reduce Motion | Test |
| --- | --- | --- | --- | --- | --- | --- |
| Drawer opens and closes | ChatScreen | snappy | position, opacity | yes | - | Chat drawer opens; Chat drawer closes |
| Glow around the composer | Motion (ThinkingGlow) | 3.2, forever | turn under a **blur** | n/a | own | |
| Words of a reply arrive | Motion (StreamingText) | 0.32 a word | **blur**, opacity, position | n/a | own | |
| Add menu opens card by card | ChatScreen, ChatAdd | bouncy, fade | position, opacity | yes | partly | |
| Attachment lands in the composer | ChatScreen | snappy | scale, opacity | yes | - | |
| Send turns into stop | ChatScreen | bouncy | scale, opacity | yes | - | |
| Jump pills, scroll to a message | ChatJump | snappy | position, opacity | yes | own | |
| Thinking and tool steps fold | ChatReplyViews, ChatScreen | snappy | height, opacity | yes | - | |
| Typing dots, working pulse | ChatScreen, ChatReplyViews | 0.6, 0.9, forever | opacity | n/a | own | |
| Effort slider | ChatScreen | snappy | **size** of the dot | yes | - | |
| Copied, toast | ChatScreen | snappy | opacity, position | yes | - | |
| Voice level | ChatScreen, AudioMemoPanel | 0.12, 0.08 | bars' scale | yes | partly | |

## Everywhere

| Motion | Where | Time | What moves | Turns around | Reduce Motion | Test |
| --- | --- | --- | --- | --- | --- | --- |
| Press on a button or row | PressScaleStyle, KoreComponents | snappy | scale, opacity | yes | - | Press on the open tab |
| Notices, operations, what's new | KoreNativeApp, OperationsPills, WhatsNew | snappy | position, scale, opacity | yes | partly | |
| Sync pill, sync mark turning | SyncStatusPill, SyncPage | snappy, forever | scale, turn | yes | own | |
| First pages of the app | KoreNativeApp, Onboarding | smooth | opacity | yes | - | |
| An empty page settles in | Components | smooth | opacity, position | yes | position own | |
| Search arms | GlobalSearch | fade | opacity | yes | fade only | |
