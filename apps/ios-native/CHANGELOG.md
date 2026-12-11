# Kore Native: what's new

One section per TestFlight version, newest first. The app shows the section
for its own version once after an update (Settings, About Kore, What's new),
and `scripts/testflight.sh` refuses to upload a version that has no section
here. Plain words for the person using the app: what they can now do, what
works better. Lines start with "- ".

## 0.3.5

A round of fixes to the editor, each one found by an automated test that now guards it.

- The caret is always a full line high. It no longer shrinks to a dot or a sliver on the empty line under a list, on an empty heading, on a blank line, after deleting back to a quote, or on the first line under a note's properties.
- Undo gives back exactly what you had. Undoing after Return and Backspace in a list no longer leaves an extra bullet behind.
- Tab and Shift-Tab indent and outdent list items (several lines at once too), move between table cells, and type a tab inside code. Numbered lists renumber themselves when you add, remove, indent or move items.
- Backspace at the start of an item first outdents it, then removes its bullet, number, checkbox, heading or quote mark. It never merges a line into a code block's fence or into the properties.
- Return keeps a quote going, leaves a table below it, splits an item where the caret is, and turns an empty heading back into text.
- Paste several lines onto a list item and they become items of that list at its indent. A copy from Kore pastes back with its nesting. Inside code, everything pastes as plain text. Tables from a web page arrive as tables, code snippets as code blocks.
- Links whose address has parentheses (like Wikipedia's) work whole. Bold words inside a link stay bold, italic right after bold shows, and an escaped star stays a star.
- Return while the [[ suggestions are showing picks the first note. When two notes share a name, the link names the folder, so it opens the one you picked.
- With a keyboard, shortcuts now match Kore on the Mac: Cmd-1 to 6 for headings and Cmd-0 for text, Shift-Cmd-7, 8 and 9 for numbered, bulleted and checklists, Option-Up and Down to move a line, Tab and Shift-Tab to indent.
- Typing in Japanese, Chinese or Korean, or dictating, is never interrupted: a change synced from another device and the autosave both wait until the word is committed, so no half-composed word is ever saved.
- Saving is safer. If a save fails, the next edit tries again and nothing is lost. A note you only open and close is never rewritten. Notes written with Windows line endings keep them.

## 0.3.4

- See what your agents wrote while you were away. When Claude, ChatGPT or another agent changes your notes through Kore Cloud, today's page opens with a short summary ("Claude edited 2 notes and added 1."), and the lines they wrote carry a small mark with who and when. Tap Why to read the reason the agent gave, Keep to accept it, or Undo to put the note back as it was. See changes lists every note they touched.
- Hold a word while reading and a lens lists the notes it could mean, with their type and folder, plus a new note by that name. Slide onto one and let go, or tap it: the word becomes a link, no brackets typed. Slide along the line first to take in more words. Hold and carry upward instead and the line moves, as before.
- On Daily, hold any line, heading or list item, not only a task, and drag it onto a day of the week: it moves into that day's note. While you carry it, the top reads "Move to Fri, Dec 11" and the day under your finger fills and grows to catch it. Undo puts it back.

## 0.3.3

- Paste from a web page, Mail, Notes or a document and it keeps its shape: headings, lists, checklists, bold, italic, code and links arrive as your note's own text, not as one flat paragraph.
- Copy from a note into Mail, Messages or Notes and it arrives formatted: no stars, hashes or brackets. Pasting back into Kore gives you the original note text.
- Note text follows the iPhone's text size (Settings, Display & Brightness, Text Size), and Kore's own size setting scales with it.
- Typing is faster in long notes: each key now takes about 4 ms even in a note of 200,000 characters, about four times less than before.
- Dictation and Japanese or Chinese input are left alone while you speak or compose; the note restyles once the words are in.

## 0.3.2

- Select words and the keyboard bar turns into format tools: bold, italic, strikethrough, code, highlight and link. A tool lights up while the words have it, and tapping it again takes it off. The same tools are in the edit menu under Format.
- Link selection: select words, tap the link tool and a Link sheet opens with your words already in the search. Pick a note to make them a link to it, or paste an address (a bare domain works) and pick "Link to web page".
- Type @ and a name to link a note, like [[.
- In the [[ and @ suggestions and in the Link sheet, every note shows its type's icon and a second line with its type and folder, so two notes with the same name read apart.
- Find and replace inside a note: More, Find in Note.
- With a keyboard: Cmd-B, I, E, K, Shift-Cmd-X and H for the formats; Option-Cmd-1 to 3 for headings, Option-Cmd-0 for text; Shift-Cmd-7, 9 and L for lists and checklists; Cmd-Return ticks a task; Cmd-] and [ indent; Option-Cmd-Up and Down move a line.
- Apple Writing Tools rewrites your words but leaves links, tags, code and properties alone, and never runs on a private note.
- A link whose words are its own address reads as a plain link. A saved YouTube moment is a pill with YouTube's mark, and a video in a list gets its moments after the list.

## 0.3.1

- Links read four ways, and you choose: a mention (a pill with the site's icon inside your sentence), a card, the real thing (a YouTube video or an X post as it looks there), or a plain link. Hold any link and pick "Show link as". The note's text stays plain Markdown.
- YouTube videos play inside the note. Scroll away and the video keeps playing in a small player in the corner; tap it to come back.
- Save moment writes the time you're at as a line under the video, ready for your words. Each saved moment shows as a chip on the video: tap it to jump there.
- X posts show the author, the words, the photo and the replies and likes.
- Paste an address on an empty line and it takes its site's look. Settings, Writing, Links sets the look for YouTube, X and other sites.
- Card pictures and site icons are kept on your iPhone, so cards show at once and offline.

## 0.3.0

- Drag a task onto a day: hold a task on Daily and lift it, the week strip wakes up, the day under your finger swells to catch it with a tick, and letting go moves the task into that day's note. A glass Undo brings it back.
- Rest the task on the month name and the strip moves on a week at a time, to reach any day.
- Notes in cards, Pinned in Edit and Add to Pinned now sit on the same edges as every other screen.

## 0.2.10

- Every screen lines up: one margin, cards with the same padding, icons in one column and text on one edge, section titles over the content they name (Apple's layout guidelines).
- Cards have no outline any more: their tone sets them apart.
- The Pinned hint on Notes lines up with the row it explains.
- Swiping a selected block away no longer leaves thin strips behind, and its highlight fades out instead of vanishing.
- Selecting a block on Daily with the keyboard open no longer makes the page jump: the block stays under your finger.
- A saved X post shows the author's photo once iCloud brings it to this iPhone, and their initials until then, never an empty grey circle.
- No lone "+" under a note's title: add a type from the ⋯ menu, a tag with # on the keyboard bar.

## 0.2.9

- Holding a block and dragging it down moves the block. It no longer opens search.

## 0.2.8

- On an empty day, "Write about your day" sits on the first line under the day's title instead of over it.

## 0.2.7

- Typing in a long note is fast again: every key used to lay out the whole note.
- A note with properties no longer redraws itself over and over in the background.
- Diagrams, HTML cards and embedded pages follow the page when you scroll.
- Today's calendar meetings show on the Daily page again.
- A note deleted on another device closes here instead of coming back when you type.
- No extra gap above a note's title.
- Lists say Today and Tomorrow again; the editor shows the full date.
- A meeting with no title becomes a note called "Meeting".
- Selecting blocks feels smooth: a swiped block's highlight shows whole at once, and a ring beside it fills when the swipe has gone far enough.
- Deselect a block by tapping it or swiping it again; tap the empty page to clear the selection.
- A note changed by sync while you read it keeps your place.
- Sync stays quiet while Kore Cloud is down, and checking for changes no longer rewrites unchanged notes.
- What's new: after each update Kore tells you what changed.

## 0.2.6

- When Kore Cloud runs out of its free daily allowance, the Sync page says so in full.

## 0.2.5

- Done tasks, tags, dates, callouts and tables look as they do in Kore on the Mac.
- A line written right under a list item stays inside that item.
- The fold arrow only shows on the heading you are on, or on a folded one.
- The month title on Daily stays centred.
- Sync waits longer between tries when Kore Cloud is down, and shows why.

## 0.2.4

- Undo works across the editor; /template no longer freezes; the # picker and /todo work as on the Mac.
- Scrolling a long note keeps its place: no jumps, no blank lines.
- Text, line spacing and lists match Kore on the Mac.
- Each folder in a note's breadcrumb opens that folder.

## 0.2.3

- Small fixes to the 0.2.2 note page.

## 0.2.2

- The note page shows the two nearest folders at the top, as on the Mac.
- Link previews as cards, and a steadier note page with its properties.

## 0.2.1

- Settings and Tasks laid out as on the Mac: pages you push into, an Inbox group, dates on the right.

## 0.2.0

- Note page, Notes home and filters match Kore on the Mac.
- The Daily header keeps the month readable; headings fold.
- Kore Cloud sync handles very large notes.
