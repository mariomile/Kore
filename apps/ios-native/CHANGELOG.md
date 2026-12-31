# Kore for iPhone: what's new

One section per TestFlight version, newest first: `## <version> (<YYYY-MM-DD>)`,
then the changes under `### New`, `### Faster` and `### Fixed` (only the
groups it has), one `- ` line each. In What's new a `- **[Icon] Title:** one
line` item (Icon is a Kore icon name) with pictures made by
`scripts/whats-new.py stage` gets a page of its own, up to four per version;
every other line is on the last page. After an update a toast names the first
such title, or the first change.
`scripts/testflight.sh` refuses to upload a version without that shape. Plain
words for the person using the app: what they can now do, what works better.

## 0.3.60 (2026-12-31)

> Tables you change by hand, tasks you drag to another day, and notes you speak

### New
- The notes the AI reads come in as cards while it reads them.
- Tick a task, in Tasks or in a note, and its check draws itself.
- Pinch a picture in a note to resize it. It rests at a third, half and all of the page.
- Change a tag's view and the titles go to their new place, so you never lose the note you were looking at.
- Put your types in order: Edit beside Types, then drag one to its place.
- Every table in a note shows its rows and columns, the empty ones too, and `/table` starts with three rows.
- Hold a cell and pick Table to sort by its column, move the row or the column, and line a column up left, center or right.
- Drag a task to the right to give it another day: tonight, tomorrow, Monday or any other. It flies to where that day is, and Undo brings it back.
- Hold the microphone on Daily and speak: your words come up at the end of today's note as you say them. Lift your finger and they are written, with Undo. A tap still records. On iPad, hold + from any tab.
- Type `/` and see everything a note can hold, in groups: text, lists, media, your types, templates and callouts.
- Pinch a note and it becomes the list of its headings, each with how many words it holds. Tap one, or spread your fingers over it, and the note opens there.
- Open an earlier version of a note and slide along the ribbon under it: the note goes back and forth, word by word, with who wrote each version.
- While an agent such as Claude writes in your notes, the Dynamic Island and the Lock Screen show who it is, the note it is in and the last words it wrote, also with Kore closed. A tap opens the note. It needs Kore Cloud with push turned on.

### Fixed
- A `|` typed in a cell stays in it, and adding rows or columns keeps a table's alignment, its indent and the spaces in its cells.
- A table you tap stays a table. Its pipes and marks no longer come back on the row you write in: the caret goes among the words of each cell, line by line, also in a table that scrolls sideways.
- Move, drag or duplicate a title and everything under it goes along. It passes the whole section beside it.
- A block moves up and down past a whole list, and the first and last item can leave theirs. Blocks picked one after the other move together, with one Undo, and the numbers count on. The empty lines between blocks stay as they were.
- With a keyboard, ⌘A takes the block first and the whole note on the second press, Tab in a table's last cell makes a row, and opening a block full size keeps the keyboard.
- Copied items paste at the depth of the line they land on.
- When an answer in the chat stops, it says why and what to do next.
- Double tap a word on any line and that word is selected, also beside bold, links and titles.
- Tap past the end of a line and the caret goes to its end, also after a link or a highlight.
- Backspace beside a divider or a picture selects it first, and what you type at its end goes under it.
- The arrows go from a table's header straight to its first row.
- With a keyboard, up and down go row by row and keep their place across, never on an empty line out of sight. A divider, a picture or a card is selected whole, and the next arrow goes past it.
- Return picks the first command of the `/` menu.

## 0.3.59 (2026-12-31)

> Kore stays quick while your agents write many notes

### Faster
- Kore stays quick while your agents or sync write many notes at once.

### Fixed
- iOS no longer asks to save a token or an API key as a password.
- With a hardware keyboard, the bar at the bottom stays away while you write.
- A note saved again right after sync took it away keeps its place in your lists.
- Undo of what an agent renamed gives the note its old name back and leaves no copy in the Trash. Put back leaves none either.
- A type whose name starts with a vowel is called right: "An expedition".
- A date or a time alone in a table's cell shows whole.
- Words before a line break in a table's cell are lit when you select them, and a tap on them puts the caret where you tapped.

## 0.3.58 (2026-12-30)

> A bar with four icons, each with a menu of its own, and Notes that opens on cards

### New
- **[Notes] A bar with four icons:** Daily, Notes, Tasks and Chat. Hold one for its menu; the last row makes something new there.
- **[Note] Notes opens on cards:** the notes you opened last, what you pinned and your folders, with search and New note at the top.
- Put a type's view in a note: type `/` and the type's name, or pick Show in a note from the type page. Change the view in one place and it changes wherever it shows, with Undo; Change only here keeps it apart. Update Kore on your Mac and iPhone before you put views in notes.
- Make a new type on the iPhone, from a name and a ready scheme. Its views have an order, the first one opens with the type, and search finds them.
- Remove a type from its menu, with Undo. Its notes, tags and values stay as they are.
- **[History] What each agent did:** Activity, in Notes and in search, goes line by line. Undo a session and what you wrote stays.
- Live pages have a list of their own, in Notes and in search. Hold one to rename it, pin it or move it to the Trash, with Undo.
- Hold a canvas, a photo or a PDF to move it to another folder or to the Trash, and a canvas to rename it. Links in your notes follow.
- A personality says which model it uses on your Mac, and goes to the Trash with its memory, with Undo.
- Settings no longer offer automations, which never ran on the iPhone: make them in Kore for Mac.
- A table with more columns than fit scrolls sideways under your finger, with its words whole. It follows the caret.
- With a block selected, slide your finger along the circles and every block it passes is selected. Slide back and it lets them go; near the edge the page scrolls by itself.
- Settings say how many Granola meetings are in your vault.
- A new note makes no file until you write in it, and you can choose its folder first.
- Search starts with cards of your recent notes, and names the folders that match.
- Record for today from the microphone on Daily.

### Fixed
- Backlinks and the Graph no longer go empty when Kore's own index is deleted while the app is open: Kore builds it again.
- Tables written without outer pipes, with a named link or with a line break in a cell show as tables in a note too.
- Columns set to the center or to the right are drawn there.
- Columns stay in line beside code, days, links and tags.
- A block you carry to the foot of the page scrolls it before your finger reaches the bar.
- Kore no longer closes when you undo, or a sync changes, the lines under a block you opened on its own.
- A block you hold while the note changes from another device goes back to its place, and nothing else moves.
- A search opened from a link answers while a large vault is read for the first time.
- A diagram, a formula, an embed or a view shows as its card with the caret on the line under it, also right after you add it.
- A word you are still composing, as in Japanese or Chinese, is saved when you leave the note or the app.

## 0.3.57 (2026-12-29)

> Tasks you share with your agents, and headings that indent under a bullet

### New
- **[Checklist] Tasks shared with your agents:** each row says who has it. Open one to approve it, send it back or hand it over.
- Tasks lists what has a person, a date or a priority, and what you write in a day. A filter shows yours or an agent's, and old checkboxes stay in their notes, one filter away.
- Headings, words, quotes, tables and pictures indent under a bullet, a number or a task, and come out again. A bullet with a heading opens and closes with all it holds.
- A page opens where it is, in its note. Pick several blocks and Page puts them all into one.
- The chat's answer appears whole, with cards of the notes it read under it, and the page stays still while you read.
- A chat opened on a note is about that note. Take it off from the row over the field.
- Ask the chat for a live list of notes and it puts one in the note you are writing.
- The X and Readwise types show their real logos wherever a type has an icon. Any type can pick them, and Remove icon brings the logo back.
- Chat keeps what you were writing. Leave a chat halfway through a message and it's still there when you come back.
- A type opens on its first view, and going back from a note returns to the view you were on.
- Fields you hide in a saved view stay hidden on every device.
- A list of notes inside a note can be a timeline.

### Fixed
- After a jump far down a long table, the mark of an agent's change stands beside its row at once.
- No selection handles stay on a saved post after Edit text.

## 0.3.56 (2026-12-28)

### New
- **[Sparkles] Live pages:** ask the chat for a page made of your notes, then correct it in words. It follows your notes.
- **[Graph] Graph around a note:** a small map and the notes linked to it, by relation.
- Let a live page act, and you tick a task or change a property from it, with Undo. It asks you first, can't reach the internet and never sees a private note.
- Share a live page as it stands: a PDF, a web page or an image.
- Search finds every page of Kore too: Tasks, Chat, Memory and each part of Settings.
- Define a collection once and show it in any note, and let a type build on another one.
- An HTML embed is as tall as what it holds.

### Faster
- Lifting a block, selecting blocks and the chat's + menu move without lost frames.

### Fixed
- Showing or hiding the properties moves the text under them smoothly, also in a note whose title is its first line.
- A deleted chat you bring back as Kore closes is still there at the next launch.
- Bold, italic and links over several lines go around the words of each line, never across them.
- Deleting in a table or beside it never breaks its rows.
- A list item dropped before a paragraph stays a list item.
- What you type is always on the page, also in a long note that has just opened.
- Search keeps the list in view until the first results arrive.
- What an agent changed far down a tall table is marked beside its row.
- Keep and Undo for an agent's change never cover the line they are about.
- A renamed folder keeps its choice to show the notes from its subfolders.

## 0.3.55 (2026-12-27)

### New
- A numbered list fits inside a bullet: every level starts right under the words of the one above, and counts by itself.
- An item can hold its own text and code, set in under it.
- Numbers typed in the text of an item become a real list, with the lines between them as the text of each.

### Faster
- Typing in a list stays fast in a note with a folded heading.
- Typing in a long table restyles the row you are on, not the whole table.
- Photos and PDFs sync a few at a time, no longer one by one.
- Opening Kore when nothing changed no longer draws every list twice.
- A canvas full of photos takes far less memory.
- Photos from Kore Cloud take up their room on the iPhone once, not twice.

### Fixed
- The page stays where you were reading when you leave Kore and come back.
- A note made from a type's board, calendar or folder opens ready for its title.
- Keep typing while another device moves the note: your words follow it to its new place.
- What another app writes in the same instant Kore saves or syncs a note stays.
- Tap at the start of a title and type: the words go in the title.
- Kore no longer stops for a moment when an agent writes in a long note.
- A date written after midnight is today's, not yesterday's.
- Typing or pasting over a selected block replaces that block alone.
- The rows of a table stay where they are while you edit one of them.
- The arrow that folds a list item stands level with its words.
- Granola stays connected when Kore wakes up while the iPhone is locked.
- Pages fade out softly under the week in Daily and under the bar in Settings, with no line across.

## 0.3.54 (2026-12-25)

### Fixed
- Select a long text and scroll: all of it stays selected.
- Indent moves everything you selected, and one Undo brings it back.
- In a daily note, swipe a block left to select it, with the keyboard up or down. For the next day, tap its date or swipe outside the text.
- Tap a bullet or a number to zoom into it.
- Zoom works on blocks longer than the screen, and on folded ones.
- The chat can no longer open the pictures and files of a private note.
- Settings says exactly what Kore Cloud gets of a private note: its pictures and files, never its text.
- Done no longer stays on after you leave a note with blocks selected.
- The daily folder counts and lists its days.
- No thin line across a web page opened with Kore.
- Short lines in What's new start under the title.
- Showing or hiding a note's properties leaves its title still.
- Tap a note to write in it: the cursor stays where you tapped, also when the keyboard is slow to come up.
- Sync no longer turns off by itself when Kore wakes up while the iPhone is locked.

## 0.3.53 (2026-12-25)

### New
- **[Search] Find a note:** search shows which words it found and where each note lives.
- **[Chat] Your chats:** the list of chats opens beside the one you are in, by day, with a search.
- **[Link] Incoming backlinks:** each note that links here shows the words around the link.
- **[Sun] Black, white and grey:** Kore starts in neutral grey; purple stays among the colors you can pick.
- What's new gives each new thing a page of its own.
- Settings, menus and pages such as Tasks, Memory and Sync are tidier, with the same names everywhere.
- Open a Markdown file from Files with Kore, edit it where it is, or add it to your vault.
- Pinned daily notes stand in Pinned, in the order you set on the Mac.
- A note's properties that its type doesn't have are shown apart, and can join the type.
- One quiet mark says which agent wrote a passage.
- The X logo on a saved post opens the original.
- Versions of a note and Recently deleted read by day, and a note changed on two devices lets you choose, with Undo.

### Fixed
- Undo and Redo follow every change in a note, one step at a time, and never bring back the wrong letters.
- Done with the keyboard up keeps the block you were on in its place.
- Return, Backspace, Space and the slash menu follow the same rules everywhere in a note.
- Words you write while Kore syncs are never lost.
- Two notes whose names differ only in capitals both stay: the second takes another name.
- The chat's status line no longer names the same tool twice.

## 0.3.52 (2026-12-24)

### New
- The app is called just Kore, under its icon, in the share sheet and in the widgets.
- Notes in cards show what is inside, in All notes and in folders: PDF pages, pictures, boards, tables, web pages and posts.
- Edit type lists the type's views: add one, name it, move it or delete it.
- The AI chat says in one line what it is doing now, and its message box glows while it works.
- Answers in the chat show note cards and pictures from your vault.
- An answer goes on while you are in another app.
- Chat: the notes an answer rests on show by title in a row under their point.
- Search puts a note that says your words close together above notes that hold them far apart.

### Faster
- A type's table opens at once, also with hundreds of notes.
- Changing tab redraws only the page you go to.
- Dragging the handles of a long selection keeps up with your finger.
- Search by meaning keeps its notes on disk, so Kore takes less memory while it waits.

### Fixed
- A note's title, properties, text and backlinks keep their places: they never overlap, and no key slips in among the properties.
- Every property row has the same height, also in a type's filter and sort.
- On a type's board every property stays inside its card.
- The app no longer risks stopping when two changes to a note are saved at the same moment.
- Incoming backlinks open and close in one movement, and closed they leave only their line.
- The title in the bar changes in place, and selecting a block never doubles its words.
- Swiping right on a wide table inside a note moves its columns and no longer closes the note.
- A chat answer survives a dropped connection, and Retry goes on from the steps already done.
- Bold, italic, code and links look right while the answer is being written.
- Renaming a note by changing only its capitals keeps the note on every device.
- After deleting an open note from its folder, Back never lands on the deleted note.
- The Icon sheet closes with a round X, and Remove icon stands under the search.
- Words pasted in a note always land where the cursor is, also at a saved post, and Undo takes them back; it could close the app.
- What you write stays on the line the cursor was on, also after two Returns in a row.
- A tap on Chat or on a tab always opens it, also while the app is busy.
- Links in the chat to notes whose title ends in a date work.
- The chat follows a growing answer and fades softly under the header.
- Links follow every rename and move: by name or path, in properties, tables and boards, and pictures in a folder you move.
- The cursor keeps the height of a title or heading when it stands after the last letter.

## 0.3.50 (2026-12-23)

### New
- A saved X post is one closed block: a tap opens it on X, a tap on a photo shows it full screen, and hold moves it, copies its words or edits them.
- The AI chat is quieter: answers, sources and changed notes read as part of the page, with fewer cards.
- Pick how much effort a model puts in, right from the chat's model menu.
- Settings, AI chooses the model new chats start on and which models the menu shows. Opus 5.6 and Sonnet 5.6 are in.
- Letting an AI app in happens inside Kore: it says who asks, and you tap the number the app's page shows.
- A type's table and list are redrawn: sort, filter or hide a field from its column, and change a status in place.

### Faster
- A type's table with hundreds of notes scrolls much more smoothly.
- Writing in a long table stays quick: a key redraws its own row, not the whole table.

### Fixed
- No more black or white corners beside the keyboard: the page goes on behind it, in chat, in search and in every sheet you type in.
- Moving a line up stops under the note's properties and title: it no longer slips in among the properties.
- A table wider than the screen keeps its columns: the words wrap inside their cell, and the bars no longer show. Tap a cell and you write right there.
- Selecting an X post or a callout highlights all of its card, and a tap in the space between two posts goes to the nearer one, never to the end of the note.
- Dragging a block past the edge of the screen never drops it inside an X post, a callout, a table or code.
- A table in an answer is a real table, with its columns aligned, also while the answer arrives.
- What the AI says after looking something up starts its own paragraph.
- In the chat, the page stays in place while you type, and a tap, a scroll or a pull on the message field puts the keyboard away.
- A task that holds a post, a video or a picture reads as words in Tasks, and editing it keeps the post.
- Holding a link always shows its note: the line no longer lifts or moves by mistake.
- Sheets and pages no longer cut their words on the left.
- A PDF's card shows the name its line gives it.

## 0.3.49 (2026-12-23)

### Fixed
- Typing in a new chat keeps the whole message box above the keyboard and the top buttons below the status bar.

## 0.3.48 (2026-12-23)

### New
- Turn into has Callout: one tap puts a block, or several next to each other, in a callout, and Text or a list opens it back.
- Turn into has Heading 1 to 3, Numbered list and Code block, as on the Mac. Several blocks become one list or one code block, and Text opens code back into its lines.
- Selecting blocks shows a cleaner bar: icons on one row, with the count and Done at the top. Move has a new icon.
- Kore times itself while you use it and keeps the numbers on your iPhone (Settings, About Kore, Timings).
- While you read, the bar shows the section you are in under the note's title. Tap it to jump to another one. The dashes at the right edge are gone.
- What you share is finished with Kore closed: the page's title, text and pictures are in the note when you open it.
- Pulling down for search draws the search field out of the row at the top, and search opens right under your finger. Cancel puts it back.

### Faster
- Search and backlinks answer at once while a sync is still bringing notes in.
- Saving a note or ticking a task no longer redraws the screens behind the one you are on.
- The tools above the keyboard are ready before you tap: the first tap into a note has less to wait for.
- The share sheet saves as soon as you tap Save, shows it on the button and closes right after.
- A sync that brings in many notes gets less in the way of what you are doing, and long task lists are put in order faster.

### Fixed
- A double tap on a word selects that word, never the last one of the note.
- The cursor stays where you tapped while the keyboard comes up, however slow it is.
- Holding a tab, or sliding along the tab bar, shows its menu only while your finger is down: letting go always closes it. Let go on a row to open it.
- An X post or link pasted while the network is down becomes its card as soon as the connection returns.
- Dates and links in a callout's title read right, bold and italic mix, and `---` draws a line.
- On a type's page, swiping right on a wide table or board moves its columns and no longer closes the page. The screen's edge still goes back.
- The bar that shows what an agent wrote no longer covers a note's title or the text under a table, callout or card.
- A quote is set in and grey, without the line at its left, as on the Mac.
- Sharing from an app that is busy no longer opens on "Couldn't save".
- Pulling down for search no longer moves or shakes the note.
- Hiding or showing a note's properties moves the text smoothly with them: the rows never show over the words.
- Opening On this day or the backlinks at the end of a page brings their rows into view, and closing them leaves the page where it is.

## 0.3.46 (2026-12-22)

### New
- Hold anywhere on a block for its menu. On a word, its first row links that word to a note.
- While you select blocks, each one has a ring that fills when it is selected.
- The bar under selected blocks has Turn into, Move, Date, Ask AI and More, with Delete apart. Holding a block lists the same actions.
- A file in a note shows the name you gave it, and moments in lists, quotes and tasks can be tapped.

### Fixed
- A note shows one cursor, where you type, never a second one left behind.
- A double tap on a link selects its word; at times it opened the link.
- Cards, link peeks and answers show every task state and footnote, and leave comments out.
- The highlight behind selected blocks stays inside its own block, callouts and tables too.
- Suggestions for links, people and tags no longer touch the keyboard.
- The tab bar no longer stays halfway up the screen after the keyboard goes away.
- X posts saved one after the other no longer touch, and a tall photo fills its post.
- A block turned into a page on a note's first line keeps its card whole, opens with a tap and is saved at once; an open page no longer covers the day's title.
- VoiceOver can open the cards in a note, and press Show on an embed.
- A note in its own folder inside its type's folder is no longer offered a move, and tapping Move to twice moves the note once.
- The same error shows once, not stacked.

## 0.3.45 (2026-12-22)

### New
- Share an X post and it becomes a note in Input/X, with a raccolta if you pick one.
- X, Readwise and Granola sync through Kore Cloud, from Connected apps in Settings.
- One set of choices for all three: folder, file name, type, tags, properties and sections, applied to the notes you already have too.
- Notes, settings and chats from the old Kore app move in, once that app has handed them over.

### Fixed
- Undoing an agent keeps what you wrote since, and says how many lines stayed.

## 0.3.44 (2026-12-22)

### New
- Slide along the tab bar and the page changes with your finger, on Tasks too.
- Search puts first the notes that hold your words one after the other, and opens on the sentence it found.
- Notes with the same name show as many folders as it takes to tell them apart.

### Fixed
- A note or file with an accent in its name is always one, never two, in Kore Cloud. An accented note you deleted or renamed with the app closed, just before this update, may come back once.
- A file changed on two devices keeps both versions, the second one as "name (conflict)".
- A new note is no longer removed because another device deleted one with the same name.
- When sync asks about many deletions, your yes removes only the notes it showed you.
- A note made private locks its embeds at once, and its earlier versions ask nothing of the web.
- Holding a block and pressing Delete never takes the one next to it.
- A selection's handles stay off the last letter, on bold text, links and emoji too.
- Previous message in a chat shows as soon as you scroll up.

## 0.3.43 (2026-12-21)

### New
- Tasks can be in progress, cancelled or deferred: hold a task's box to pick.
- In Tasks and the widgets, in progress and deferred count as open, cancelled as closed.
- A comment between %% signs on a line stays hidden until you edit that line.
- Footnotes are numbered, and a tap on a number shows its words.

### Fixed
- With many changes going up to Kore Cloud at once, each answer lands on its own note, and deletions are counted right.
- A selection starts at the first letter of each line, without covering bullets and checkboxes.
- The handles of a selection no longer cut into its first and last letters.
- Return on a finished link moves on to a new line, without changing or splitting the link.
- A private note looks up nothing on the web when you paste a link, change how one looks or see its card in All notes.
- Pasting an X post on an empty line keeps the page with the caret when the card arrives.
- Undoing a repeating task's tick in Tasks also removes the next one it had added.
- An embedded page shows its address while its preview loads, and stays locked in private notes.

## 0.3.42 (2026-12-21)

### New
- Hold a block still for its menu, or hold and drag to move it.
- Hold a tab and slide along the bar for your recent days, notes and chats.
- Swipe a note left to pin, move or delete it, in Home, Related and Search too.
- In long chats, Previous message takes you back to where a message began.

### Faster
- Typing in long notes is faster, in lists and headings too.

### Fixed
- Selecting text starts at the right place and stays on its words while you scroll.
- You can leave empty lines between blocks, before an X post or a card too.
- Return at the end of a line that ends with a link no longer splits the link.

## 0.3.41 (2026-12-21)

### New
- Chat: pick the model from a menu with each provider's logo, recent models first and Other models for the rest, with GPT-6.3 Astra, Opus 5.5 and Gemini Carbon in the catalog.
- Chat: see which notes a reply read or changed, as cards above it.

### Faster
- The chat drawer scrolls smoothly.

### Fixed
- Search results show the note's words, never its property lines.
- The outline handle no longer touches the edge of the screen.

## 0.3.40 (2026-12-20)

### Fixed
- A block dragged to another day stays on the page if that day's note can't be written, and Undo takes back exactly the lines that moved.
- A note that can't be read, or isn't downloaded from iCloud yet, is never written over.
- Renaming, moving or deleting a note waits for its last save, and an older task list never replaces a newer one.

### Faster
- Base views show their fields without opening every note again.

## 0.3.39 (2026-12-20)

### New
- Bullets with lines under them fold and open from the chevron beside them, and the fold is saved in the note.
- A swipe back from a zoomed block goes up one level at a time.

### Faster
- A lighter editor: the trial engine nobody used is gone.

## 0.3.38 (2026-12-20)

### Faster
- Renaming, moving or deleting a note no longer holds the page while its last edits are saved.

### Fixed
- A note moved from a list right after you typed in it takes the last words with it, and leaves no copy behind.
- A note open in another tab follows its file when you rename or move it, or its folder.

## 0.3.37 (2026-12-20)

### New
- The outline shows from a note's first section, and lists headings as you read them, without link brackets or marks.

### Fixed
- A block moved to another note keeps its links: those inside the same note now follow it too.
- A find that jumps far down a long note keeps the line it found on screen.

## 0.3.36 (2026-12-20)

### Faster
- Related notes, graphs and views look notes up without going through the whole vault.
- Changing a view no longer reads every note again, and search by meaning ranks notes faster.

### Fixed
- Sync tries again when it could not save where it was, and held deletions stay held.
- When a save fails and you keep writing, the next save keeps every line.
- Links to a block follow it when you move it to another note, and links to other blocks stay as they are.
- A view always shows its newest read when the vault changes quickly.
- A new note made in a view is saved once, with its type and values already in it.
- When the microphone can't start, a memo says so at once, and speaks of Settings only when the permission is missing.

## 0.3.35 (2026-12-19)

### New
- Tags show their sub tags, nested as on the Mac.
- Note names and folders follow the vault settings of your Mac, through Kore Cloud 0.9.6.

## 0.3.34 (2026-12-19)

### New
- The outline beside a note follows you as you scroll, and opens out of its own dashes.

### Fixed
- A note's header shows all its tags, also those written on a line of their own, next to its type.
- A tap just under the date in Daily opens the keyboard.
- Attachments, covers and voice memos follow the vault's folders.
- No more black bands beside the keyboard in All notes and the other pages.
- The back button is the same round button as ⋯.
- A typed note with no filled property no longer shows an empty grey pill.
- Removing a tag leaves code and links that hold the same word alone.

## 0.3.32 (2026-12-19)

### New
- Blocks: same actions in the same order as on Mac, tables and code move as one block, table rows reorder, Copy link to a block.

### Fixed
- A list item after a blank line moves with its parent.
- Move up and Move down work on paragraphs, tables and code with a blank line around them.
- Zoomed into a block, its first line is no longer behind the bar, and a swipe back returns to the whole note.

## 0.3.31 (2026-12-19)

### New
- Kore Cloud can wake the app in the background to sync (needs the Kore Cloud push key).

### Fixed
- A post saved from X under a bullet is drawn as its card, not in loose pieces, and an X link pasted in an empty bullet becomes the card there.
- The Today widget shows today's tasks and notes again, and a task ticked there is ticked in its note.
- When speech recognition is off, Kore says why a memo waits once, after the recording, and no longer at every launch.
- iCloud Drive is offered only on an iPhone where it works.

## 0.3.30 (2026-12-18)

### Fixed
- An X link pasted in a note becomes the same card the share sheet saves, with the post's words and photos, and what you type next goes on its own line.
- A new vault named like one you deleted no longer starts from the old one's sync record, with Kore Cloud or GitHub.
- A recording started with Siri while your vault is still opening waits for it, so it is always saved.

## 0.3.29 (2026-12-18)

### New
- Each search result says where the note lives and what type it is, so two notes with the same name are easy to tell apart.
- After an update, a dot on the Settings button stays until you have read what's new.

### Fixed
- The share sheet saves again: "Couldn't save" is gone, the same post shared twice is saved once, and "A note" lists your notes after you open Kore once.
- Posts from X get their words and photos again, and photos that reach the iPhone after their note show by themselves, instead of gray text.
- Selecting blocks no longer moves the page. Each selected block's card lines up with the text on both sides and is as tall as its lines. The round checks are gone: tap a block to add it or drop it.
- VoiceOver reads every block while you select, says whether it is selected, and selects or deselects it.
- With "Start with a bullet" off, Daily no longer keeps the iPhone busy without end, which slowed the app and drained the battery.
- A table or a code block is selected, moved, copied and deleted as one block, never row by row.
- Scrolling with blocks selected is lighter in long notes.
- Articles saved from a wiki no longer carry its notice boxes, "edit" links and bits of raw links.

## 0.3.28 (2026-12-18)

### New
- The share sheet is Kore's own: pick where it goes (today, a note or a folder) and how it looks, with a preview of the post, page, photo or PDF. What you save is kept even if iOS stops the sheet halfway: it lands in your notes the next time Kore opens.
- Share with private link, in a note's ••• menu: with GitHub connected, the note becomes a secret gist and its link is copied. Once shared, Published URL opens it, copies it, updates it with the latest note or unpublishes it. Locked notes are never shared.
- Export as HTML, in the same menu: the note as one page with its pictures and tables, to save to Files, print or send.
- Show who wrote each line, in the same menu with Kore Cloud: the lines an agent wrote are tinted, each agent in its own color. Lines you wrote or changed stay plain.
- Notes edited on two devices at once are listed in Settings, Sync, under Needs review, and the sync button says so until you choose what to keep.
- With GitHub, Sync says which step is running and since when.

### Fixed
- Plain text shared from another app is saved as its words, and so is a text or HTML file.
- Opening a pairing link for the Kore Cloud this iPhone already uses says there is nothing to do. A link for another one, or opened from another vault, asks first, then moves the iPhone over to it.
- Icons beside text that wraps sit on its first line: error messages, conflict notices, tasks, cards and canvases.
- Emoji are no longer offered as icons for notes and types. Icons you already have stay as they are, and Remove icon takes one off. Types still have Kore's own symbols.

## 0.3.27 (2026-12-18)

### New
- Typing shortcuts as in Kore on the Mac: an arrow typed as -> becomes a real arrow, two hyphens a long dash, (c) a copyright sign, on the space after them and never inside code.
- [] or [x] and a space start a task; + and a space a circle task.
- Backspace right after a replacement puts back what you typed, and one undo takes it away.
- A third Return at the end of a code block leaves the block, as on the Mac.
- Type / and pick Math to write a formula and see it drawn, or Attach file to add any file to the note.
- With a keyboard: ⌘⇧K starts a link to a note, ⌘⇧Return makes a circle task.

### Fixed
- The caret at the start of a bullet or a task stands before the first letter. It used to cut through it.
- The first tap in a note after opening the app keeps the caret where you tapped. It could jump to the end of the note, and on a list item what you typed could land before the bullet.
- A jump to a heading in a very long note lands on it. It could stop a third of a screen away.
- An X post shared to Today is saved as its whole card, as in Kore's main app: who wrote it, all its words and its photos, under Links. It is also saved when X sends the link with words around it.
- An X card shows the post as Kore's main app does: the date, the post it replies to or quotes, all its words with their line breaks, and up to four photos.
- Several lines pasted into a list item stay in that item.
- The bar over the keyboard matches Kore's main iPhone app: flat, the tools side by side from the left.
- Property names, values and the share sheet now follow your Text Size setting, and so does the Search button on Notes.
- The thinking dots and the thinking line in chat hold still when Reduce Motion is on.
- The type pills on a note open faster, and so does the Tasks page.
- With VoiceOver, a note in a list now offers Pin, Move and Delete.
- Folders kept out of search by meaning in Kore on the Mac stay out on this iPhone too.

## 0.3.26 (2026-12-17)

### New
- Share into any folder: pick it in the share sheet, browse its subfolders or search by name. A video keeps its transcript, an article its text and an X post its words and photos.
- A new note can go in any folder too, from the same pages.
- Space used on the Sync page, as in Kore on the Mac: notes, history and trash apart, PDFs and images against their own limit, your Cloudflare plan, sizes in MB or GB.

### Faster
- Your notes are on screen as soon as the app opens, from the list kept last time, while it checks for changes behind them.
- "Preparing notes" only shows the very first time a vault is read, never after an update.
- Kore Cloud starts syncing the moment the app opens or comes back, without the spinner for an ordinary check. The spinner shows only when a sync takes longer than a second.

### Fixed
- The share sheet closes with a round button, like the pages it opens.
- Sharing a page only reads web addresses, stops at 8 MB and gives up on a server that hangs.
- Two notes shared at the same moment never write over each other.
- Tags and types open from any screen straight onto their list.
- A tap in a long note keeps the caret where you tapped, even when the keyboard is slow to come up. It could jump to the end of the note.

## 0.3.25 (2026-12-17)

### New
- Search reads every word of every note on this iPhone, right from the first day. Filters such as `prop:status=open`, `links:Atlas` and `#work` work too, and Chat searches the same way.
- Tick a repeating task while writing and its next date appears at the end of the note, as it does in Tasks.
- Daily notes kept in another folder, or named another way, are recognized without setting anything up.

### Faster
- Very long notes open on their first screen right away, and the rest gets ready while you read.
- Typing in the middle of a very long note is as quick as in a short one.
- The app opens sooner.
- The first open reads your vault once and remembers it, so lists, backlinks, tags and tasks no longer go through every file.
- Swiping from day to day is smooth, also when the days are full of saved posts and tasks: the days beside are ready before you get there.
- Pictures are there when you reach them, and stay ready when you come back to a note.

### Fixed
- The properties of a note stay inside the page, however long a value is.
- Tap anywhere in a note and the cursor appears there once, instead of showing up higher and then moving, and its line stays just above the keyboard.
- A saved X post is one neat card: its headings read as headings, it ends right after its last line or picture, and "On this day" sits below it.
- Long notes scroll all the way to their end, and keep their length while you scroll, so the scroll bar no longer jumps.
- Going to a heading or a search result far down a long note lands on it.
- When a note changes on another device, the line you are reading stays where it is.
- The dots under the days of the week are no longer cut.
- Backlinks find every link to a note: by title, by another name, by folder, or from its properties. With two notes of the same name, a link counts for one of them only.
- Types and tags count the same notes as on the Mac. Templates, daily notes and simple mentions stay out of the counts.
- Titles match the Mac, also when they end in an apostrophe, sit far down a long note or contain a `#`.
- Checkboxes inside code no longer show up in Tasks.
- A save that fails is tried again right away.

## 0.3.24 (2026-12-16)

### Faster
- What you write reaches Kore Cloud right away, as on the Mac: only the note you changed is sent, without checking the whole vault first.
- Many notes arriving together update only their own rows, so lists stay smooth while Kore Cloud fills them.
- Twenty notes go up at once instead of five, so a first sync and big changes finish sooner.

### Fixed
- After Kore Cloud has a problem, your next edit is sent straight away instead of waiting up to five minutes.
- The sync button no longer flashes each time you stop typing. It shows only when sync needs you, or when you ask for it.
- What you type while a note is being sent is kept when another device changed the same note.
- A slow photo upload no longer holds your notes back, and a photo that can't be sent now shows in the sync status.
- Moving blocks to another note syncs both notes together.
- Deleting 20 or more notes or files at once now always waits for your yes, in both directions and however big your vault is. Until you answer, not one of them is deleted.
- A private note stays on this iPhone even when its properties have a mistake in them.
- Undoing a deletion right after it synced no longer sends the note back to the trash.

## 0.3.23 (2026-12-15)

### New
- Instinct shows its own logo in Connect Agents, in its row and at the top of its sheet.
- Create a type from any tag page: the gear opens the type editor, and Save writes the tag's definition note as the Mac does.
- Rename a tag everywhere at once, from its settings: see how many notes change before you confirm, and undo it after.
- The type editor does what the Mac's does: start from a ready-made type, let Chat suggest properties, pick the folder and template for new notes, build on another tag.
- New notes of a type start with its template, its starting values and the day they were created. Adding a type to a note fills in only what is missing.
- A tag's page wears its name and icon and counts its own notes.
- Note templates in Settings, Writing: make, rename and delete the templates the / menu inserts.
- Date & time in Settings, Writing: date format, first day of the week and 12 or 24 hour time, used across Today, the calendar, tasks, events and note lists.
- Due-task reminders can be turned on and off in Settings, Writing. They start off, as on the Mac.
- Automations in Settings, AI in Kore: add the Memory curator and Weekly review, or write your own. They run from the Mac app.
- Convert to Kore layout in Settings, Vault, for vaults that come from Obsidian: preview which folders become daily notes, attachments and templates.

### Faster
- Search answers in a blink, even with thousands of notes, and its list no longer redraws twice per letter.
- Opening Kore no longer sends every note to the iPhone's own search again, only the ones that changed. Easier on the battery.
- Notes open and type more quickly, and Kore starts sooner.

### Fixed
- The arrow next to a note's title now folds its properties instead of hiding the whole note.
- Saving a type no longer wipes its option colours, and leaves every line you did not change exactly as it was.
- Renaming an option updates that value in every note of the type.
- Renaming a property offers to move its values to the new name, as the Mac does.

## 0.3.22 (2026-12-14)

### New
- Selecting blocks works like Craft: every block shows a round circle on the left, and a tap selects or clears it. While selecting, a tap never starts typing.
- Hold and drag any selected block to move all the selected blocks together, in their order, even when they are apart. One undo puts them all back.
- The selection count and Done sit in the action bar instead of the round check at the bottom right. A swipe down or a tap on empty space also ends the selection.
- Move works with several blocks selected. Zoom explains that it opens one block at a time.
- Settings pages (Writing, About, Appearance, Sync, Connect Agents, Connected apps, Vault, Vaults) use the design system's cards: one card per group, plain icons in one column, values on the right.
- Memory, Versions and Recently deleted use the same cards, Memory switches Episodes and Overview with the plain segmented control, and Versions opens as a fitted sheet.
- Type pages, bases and collection cards: one view bar with a filled pill for the view and a round options button. Chips are neutral and the press style is the same everywhere.
- Canvases and bases open with the title on the left, beside the back button.
- The chat drawer groups Pinned and Recents under plain labels, and marks the open chat with a check.
- Onboarding sits on the 16 pt margin, with one filled primary button.

### Fixed
- Selecting two blocks now highlights both: a highlight no longer stays behind where a block used to be after an edit.
- The selection highlight is one clean rounded fill that covers the whole block, with no second band over its first line.
- The title's # no longer shows while blocks are selected.

## 0.3.21 (2026-12-14)

### New
- Kore Native now follows Kore's design system screen by screen: one set of colours, type sizes, spacing and corners, read from the same token files as the Mac.
- Notes home: rows show a plain icon instead of a grey tile, text lines up on one edge, and the Pinned and Types labels carry their count and Edit.
- Notes, Folders and Types switch with a plain segmented control; All notes and a folder open with a back button and the title on the left, with the count beside it.
- Note rows: a lighter date, and type chips in neutral grey so only tags carry the accent.
- Sort and Filter sheets fit their content, keep a close or done button in the corner, and mark the choice with a check instead of a coloured row.
- Tasks: date chips are filled pills, group labels line up with the task text, and the task sheet uses cards with 44 pt rows. Only overdue dates are red.
- Settings: titles sit on the left, search is a button in the header, and the rows are plain icons in cards. Appearance uses one segmented control for text size, font, spacing and corners.
- Sync, AI, Agents and Connected apps: logos and icons share one column, active choices show a check, and only Delete is red.
- Note page and Daily: titles are semibold, the Daily header sits on the 16 pt margin, and backlinks drop the grey disc.
- Chat: the empty state shows the Kore mark without a tile, and the composer sits on the 16 pt margin.

## 0.3.20 (2026-12-14)

### New
- Video and audio files in a note (`![[clip.mp4]]`, `.mov`, `.m4a`, `.mp3`, `.wav`) play right in the note, one at a time.
- A PDF in a note shows its first page above its name; tap to open it.
- Code blocks colour keywords, strings, comments and numbers for the language the block names.
- Typing [[ can offer people from Contacts; picking one makes their note with their email and phone. Turn on Suggest contacts in Settings, Connected apps.
- Reopening a note puts the caret back where you left it; a new note starts at the end of its title.
- Changing a note's title line renames its file, and links follow, when you leave the note.
- Tap a bullet or number to zoom into that item. The zoom bar is a breadcrumb you can tap to go back up.
- Tapping a #tag in a daily note offers Open #tag or Turn this line into a #tag note.
- Turn into has a Page tile.
- A first or last paragraph that is only #tags tucks away, since the Type field shows them.
- Keyboard shortcuts: Cmd-Shift-J asks AI about the selection, Cmd-Shift-. and Cmd-Shift-, zoom in and out, Cmd-Shift-M moves the block, Cmd-Option-Return folds the heading, Cmd-Option-P turns the block into a page.
- A note's icon sits at the start of its title line, as on the Mac.
- Adding a file over 25 MB says so: git keeps every version, and GitHub rejects files over 100 MB.
- The chat's context chip shows what it reads, all notes or the notes you picked, up to five.
- Each chat reply shows which notes it used, in a small pill you can open.
- When the chat edits a note, the edit shows as a line diff.
- The chat shows Thinking while it works, the model's summary when it shares one, and Thought for 12s after.
- The on-device model can give a note a type and give a type an icon.
- Sharing from Safari keeps the page's selection and description; a new Text option quotes them under the link.
- A note with sync conflict markers from another tool opens with both versions and a choice of what to keep, as on the Mac.
- When an agent shows you a note, Kore opens it and lights the passages it named.
- Lines an agent writes into the open note write themselves in, with the agent's avatar on the last line.
- A failed move, delete or refused task change says so in a small pill above the tab bar; tap it to dismiss.
- A task added from the capture sheet opens its edit sheet, ready to type.
- The task edit sheet edits the text like a note: [[ links, #tags, bold, italic, code.
- Tasks says Couldn’t load tasks. with Try again when the vault cannot be read.
- Swipe the Daily week strip to look at other weeks without leaving the day you are on.
- A type can have an icon and build on other types, and Save and show notes opens its notes.
- Settings search shows each setting's controls right in the results.
- The chat keeps the notes you picked for the whole conversation.

### Fixed
- A save that meets a change from elsewhere merges it into the note instead of leaving a conflict copy.
- Two different versions of a picture or PDF from GitHub keep this iPhone's file and add GitHub's beside it as "name (conflict)", as on the Mac.
- Appearance text size reads Small, Medium, Large.

## 0.3.19 (2026-12-14)

### New
- When a note changed on another device while you were typing in it, Kore asks: Keep mine, Load theirs or Keep both. No more conflict copies in your notes.
- Links to a heading or a line, like [[Project Atlas#Next]], open the note right at that spot.
- Opening a search result scrolls to the words you searched and lights them up for a moment.
- Hold the Daily tab for the last six days, and the Notes tab for the notes you opened last on this iPhone.
- Paste a file (a PDF from Files, a document from Mail) into a note: it is saved with your attachments and embedded.
- Share a page, post or video with Kore and pick how it lands: a link, a card, a large card or an embed. Kore remembers your pick.
- The Today widget comes in a large size, with more tasks and more of today's note.
- All notes has a Linked by filter: the notes a note links to.
- Show in All notes picks a kind of file: PDFs, images, web pages, audio and video, views or other files.
- The chat's All notes chip opens the note picker, so you can chat about specific notes.
- The chat can give a note a type, or take one off, with Undo.
- Pull down on a note to search.
- Attach PDFs, text, Markdown, CSV and JSON files to a chat. Claude, ChatGPT, Gemini and OpenRouter read PDFs as they are; other models get their text.
- The chat can give a type an icon and change its properties, with Undo.
- Hold inside a table for Table: add a row above or below, a column left or right, or delete one.
- A callout written `> [!tip]-` starts folded and `+` starts open; tap its chevron to fold it.
- The Task button with nothing typed opens a new task for today.

### Fixed
- Holding a task offers Edit, its priority with a check on the current one, and Open the day when it lives in a daily note.
- Share on a note sends its text with the title as the subject, without the properties block.

## 0.3.18 (2026-12-14)

### New
- Type a day after [[ and Kore offers its daily note: tomorrow, next friday, in 3 days, 12/25, dec 25. Pick it to link that day.
- Chat answers show tables, note cards you can tap to open the note, images and dividers, as they do on the Mac.

### Fixed
- Connect Agents lists the same agents in the same order as Kore on the Mac.

## 0.3.17 (2026-12-14)

### New
- Personalities, in Settings, AI in Kore: pick the plain assistant or one of your agents, make a new one, and hold it to edit its soul or memory. The one you pick rides into every chat.
- The chat title opens its menu: your recent chats, then New chat, Rename, Copy chat, Save as note and Delete.
- Under every answer: Copy reply, and Save reply as note, titled after your question.
- Handoff with Kore on the Mac: the note open on one shows up on the other, ready to continue.
- Kore links work on the iPhone: kore://today, a day, a search, a note by its title, and kore://append, checkbox or task to add a line to today.
- Double tap Daily to write at the end of today, Notes to search all notes, Tasks to search your tasks.

### Fixed
- Coming back to Kore on a new day, or keeping it open past midnight, lands on today.
- A note that can't be saved says so, and keeps your typing until the next save works.
- Connect Agents shows the same steps and commands as Kore on the Mac for Claude Code, Codex, Cursor and any other app.
- Opening a chat from the Chat button's list opens that chat, not an empty one.
- A private note never fetches link previews or site icons.

## 0.3.16 (2026-12-14)

### New
- Sync starts from its cards: tap Kore Cloud or GitHub and its own steps open. For Kore Cloud, scan the code or paste the link, then watch your notes come in. Switching from one to the other asks first.
- Connect Agents (it was Other AIs): tap Claude, ChatGPT, Grok, Instinct, Claude Code, Codex, Cursor or any other app for numbered steps, each with its own button to open the app or copy the link, command or message, and see when it is connected.
- Open any folder in Files as a vault, from the first screen or Settings, Vault: On My iPhone, a drive, or another app's storage. Kore keeps reaching it across launches, and asks for it again if it moves out of reach.

### Fixed
- Every page scrolls to its last row, clear of the tab bar: Connect GitHub on Sync and the last agents are reachable again.
- A pairing link pasted from a message, in quotes, or split over two lines is accepted.
- Disconnecting this iPhone from Kore Cloud takes it off the Mac's device list too.

## 0.3.15 (2026-12-13)

### New
- The Notes home lists every type you haven't pinned, with its note count, under Pinned: a type made on the Mac shows up here on its own. Tap one to open it, or hold it to pin it.
- Kore Cloud syncs while the app is closed: iOS wakes Kore now and then to bring in what changed on the Mac and send what is left. Nothing is deleted on either side until you open the app.
- Versions: in a note's menu, every version Kore Cloud keeps, by day, with who wrote it (this iPhone, the Mac, Claude). Tap one to read it with what changed marked, then Restore it or go back. Restoring makes a new version, so nothing is lost.
- Recently deleted, on the Notes home: notes deleted on any device or by an agent, kept for 12 months. One tap brings a note back where it was.

- On this day and Incoming backlinks start closed, as Kore on the Mac: tap the header to open them, and they stay open until you quit the app.

### Faster
- Notes open in about half the time: a 20 KB note in about 115 ms, a 300 KB one in about 300 ms instead of almost a second.
- Search shows results as you type, with no wait, and the related notes arrive alongside them.

### Fixed
- Kore Cloud never writes over a private note: it keeps its text, nothing of it is sent, and a change made on another device lands inside it, on this iPhone only. The note's earlier versions leave Kore Cloud with it.
- Two edits Kore Cloud can't merge keep both inside the note, yours first, exactly as Kore on the Mac does. No conflict copy files.
- Reconnecting Kore Cloud, or a sync record that was lost, asks before moving many notes on this iPhone to the trash, and sends nothing until you answer. Deletions that arrive over many pages count as one.
- Saying yes to a held deletion deletes only the notes it listed; any that went missing since are held again.
- A change that arrives while a note can't be read is applied once it can, instead of being skipped.
- Leaving the app right after typing sends the change to Kore Cloud straight away, not at the next launch.
- Holding the back button lists the screens behind it again: on a note just opened the list came up empty and nothing opened.
- Moving a folder of notes, here or on another device, no longer pauses Kore Cloud as if they were deleted. Deleting many notes still asks first.

## 0.3.14 (2026-12-13)

### Fixed
- Kore Cloud keeps its sync record per vault: opening another vault, or the iCloud vault Kore on the Mac also uses, starts that vault's own first sync, which never deletes anything in Kore Cloud. Before, the old vault's record made the notes the new one lacked look deleted, and the safety pause stopped it.
- With Kore Cloud on, your notes live on this iPhone, never in iCloud Drive, where iOS can take files off the phone and a missing note could read as a deleted one. Connecting Kore Cloud from an iCloud vault makes a new vault here that Kore Cloud fills. An iPhone already syncing an iCloud vault pauses and offers Move notes to this iPhone; the iCloud folder stays as it is.
- A new vault joining Kore Cloud only downloads: it sends no starter notes and deletes nothing.
- While Kore Cloud is on, iCloud Drive vaults show in the vault list and at first launch but stay closed, with the reason.

## 0.3.13 (2026-12-11)

### New
- A folder's subfolders in the grid look like folders, with their newest notes peeking out, as on the Mac.
- The folder page is the Mac's: path and count, list or grid beside the title, subfolders A to Z with what each holds.

### Fixed
- Every button in the Daily header, the Tasks chips, the chat composer and the sync pill takes a full 44 pt tap.
- Tasks rows sit on the page, with no band behind them, and Today, Upcoming and the other views show their empty message when they have nothing, instead of a blank page.
- With nothing pinned yet, the Pinned hint lines up with the row below it.
- A link tapped while Kore first reads a large vault opens the note it names, from any folder, and never makes an empty copy: a name it can't place yet says to try again in a moment.
- While Kore first reads a large vault, a pill above the tab bar counts the notes ("Preparing notes… 12,345 of 100,002"), and a search that finds nothing yet says "No matches yet" with the count under it while you type. The app stays responsive during the read.
- Vault note counts count notes only (no daily notes, templates or tag pages), and one note reads "1 note".
- Back and the trailing round button stay in the same place across All notes, a folder, a type page, a note and Settings.
- In search the tab bar hides with the keyboard instead of riding on top of it.
- The assets and audio-memos folders show under Folders like any other folder, with their PDFs and other files on the folder page, and a note filed there is a note like anywhere else. Like Daily and Notes they can't be renamed, moved or trashed. Only an asset's own description (`photo.png.kore.md`) stays out of the notes.
- Callouts are tinted blocks rounded on every corner, with no coloured bar down the side: the icon and the title carry the kind, and each callout keeps a little room above and below. A plain quote has a thin accent rule down its left, as on the Mac.
- A canvas or base opened from search, a folder, recents or a link opens as its board or database, never as its file text.
- The note menu fits on screen: Pin, Rename and Move share one row, and type, tags, properties, icon and cover sit in one submenu.
- A base whose filters, formulas or names are written over several lines (YAML `|` or `>` blocks) opens and computes as on the Mac, instead of losing those parts.
- Quoted text with escapes like `\n` or `\"` in a base or a type note reads as the Mac reads it.
- Canvas cards show tasks as checkboxes and tags as pills, not `[ ]` and plain text.
- Focus mode quiets the page without opening the keyboard: the pill reads "Focus" until you type, and nothing dims until you write.
- A table's frozen columns start at None, as on the Mac.
- View options, Sort and other sheet rows are a compact 44 pt, the last row is never cut, and View options explains where its settings are kept.
- A link to a file in a folder shows just its name (`Launch map.canvas`), and a note scrolled past its title shows the title in the bar.
- The month picker shows months as plain text, with only the chosen month filled.
- A link on its own line, in a list too, is the Mac's card: its picture across the top, title, description, the site with its mark (LinkedIn's for lnkd.in), and buttons to change its look or open it. A list keeps its bullet beside the card, and a tap on the card puts the cursor on its link.
- A collection in a note looks like the Mac's: its type, count and a way to its page on top, view options and remove beside them, a switcher with only the views the type can show, and a table with row numbers, column icons, grid lines and a New row.
- A typed note opens with its properties folded into one line, as on the Mac: the type, then its first two filled fields. The chevron opens the full panel and folds it back.
- Canvases, from the Notes home: every board as a card that draws the board itself, with its name and folder, two to a row. Boards in an Archive folder wait behind a closed Archived pill.

## 0.3.12 (2026-12-11)

### New
- Bases open as database pages, as on the Mac: a .base file shows its views as a table, a board or a gallery, with its filters, sorts and formulas. Rename, add or delete a view, change its sort, grouping, filters and columns, and the base file keeps the change.
- Edit a base's cells and add a row from its table: the new note lands in the folder the base reads.
- `![[Projects.base#View]]` in a note shows a card with that view's first notes and a button that opens the base.
- A type's page has saved views: switch, add one with a layout, rename or delete it. View options filter by any field, sort by several, group, pick the shown fields and freeze columns.
- A type's view inside a note: a collection shows as a live table, board, calendar or grid, with its own view options, and /Type inserts one.
- Canvas boards open from links, embeds and the file list, with their cards, groups and arrows.

### Fixed
- Focus mode puts the caret after a note's properties, never inside them.
- The relation picker no longer offers a note that is already linked.
- On this day shows each note's first three lines in full, even when they are short.

## 0.3.11 (2026-12-11)

### New
- Sort the Notes list by Last opened: the notes you opened most recently come first.
- A type's folder page, like Projects, has the list or grid switch and the sort, as on the Mac. The grid shows each project as a card with its status and how many notes it holds.
- Every heading with something under it shows its fold arrow, without tapping on it first.

### Fixed
- A type's table lists the most recently edited notes first until you pick another order.
- A lnkd.in link shows the card of the page it points to: the site's own name, and a video card for YouTube.
- A second new project made right after another gets its own folder instead of landing inside the first one.
- A project's status in its properties shows in its colour, like on the folder rows.

## 0.3.10 (2026-12-11)

### New
- A type's page opens as a Board, a Calendar, a Timeline or a Grid, as on the Mac. Board lanes follow a select, a status, a checkbox or a person; move a card with its menu, or add one straight into a lane.
- Calendar shows the month with a dot on each day that has a note, and "New on" adds a note on the day you picked. Timeline lays notes out by date, zooms by week, month or quarter, and jumps back to today.
- Grid shows each note as a card with its cover and fields.

## 0.3.9 (2026-12-11)

### New
- New opens straight on a text field: type, pick Daily, Task or Note, and send. The line lands on today's daily, as a task for today, or as a new note titled by it. With nothing typed, the chips still open their screens and the mic records a memo.
- In a type's table, select values show in their option's colour, a "+ New" last row adds a note titled as you type, and a footer counts the notes and how many fill each field.
- A folder's title sits on one line in the top bar, with the folders above it and how many notes it holds.

### Fixed
- The tag list counts only the notes that are a tag, as the Mac does, so its numbers match the Types list. A #tag written inside a sentence no longer counts.
- Holding a word and sliding down no longer opens search.
- The end of On this day scrolls clear of the tab bar.
- A folder of projects lists only the projects filed in it.
- On this day shows a day's lines as one paragraph.

## 0.3.8 (2026-12-11)

### New
- Focus mode, from a note's ••• menu: the header and tab bar step away, the rest of the note fades except the line you are writing, and a small bar keeps the word count and a way out.
- Incoming backlinks have a ⋯ menu: Expand all, Collapse all, and sort alphabetically, by date or by number of mentions (tap again to flip the order).
- In the chat, links to notes in an answer open the note, even when written as a file path.
- In the chat, the steps the assistant took fold into one "Worked · N steps" line, and a step that failed shows as a quiet "Couldn't ..." row you can tap for the error.

### Fixed
- Kore Cloud no longer deletes notes that iOS moved to iCloud to save space. Those notes are asked back instead, and nothing is deleted because of them.
- A large deletion from this iPhone is now held back as a whole until you say yes, and the pause lists the notes it would delete. Before, it could slip out a little at a time.
- GitHub sync also keeps notes that iOS moved to iCloud, and syncs nothing while the vault's folder is unavailable.
- On this day now lists the same notes as the Mac, including the day a note was made from its created date, and skips templates.
- "Make private" is now "Lock note", as on the Mac.

## 0.3.7 (2026-12-11)

### New
- Edit a type: from a type page's ••• menu, rename it, pick its icon and colour, and add, rename, reorder or remove its fields.
- Edit table cells in place: tap a cell in a type's table to change its value, and it saves at once.
- Pinch the daily page to see the whole month: each day shows if you wrote, tasks done and notes made. Pinch open on a day, or tap it, to read it.
- Hold the back button to jump to any page further back.

### Fixed
- Pictures still in iCloud now download and appear as soon as they land, in X post cards, link cards and the page. Before, an X post showed a line of raw text and no face until the app was restarted.
- No more big empty gap between a picture at the end of the day and On this day.
- Folding On this day keeps its header still under your finger, as on the Mac; the rows fold under it instead of the page jumping down.
- Ask about this note opens the chat with the note attached.

## 0.3.6 (2026-12-11)

### New
- About this note: the first row of a note's ••• menu shows its type and when it was last edited, its open tasks (tick them right there), its latest decision, the agents that worked on it this week and why, and an "Ask about this note" button that opens a chat about it.
- What's new lives in Settings, About Kore: every version with what is new, faster and fixed. After an update a small note names the headline change, with a button to the full list.

### Faster
- Long notes open faster: a 5,000-line note opens in about a third less time.

### Fixed
- Find in Note matches what you see. It no longer counts the hidden stars of bold or other syntax, closing it puts the caret back where it was, and Replace All undoes in one step.
- What you type is saved the moment you leave the app or close the keyboard, not a moment later.
- Each Return can be undone on its own. With a keyboard, Shift-Return starts a new line inside the same list item, and Escape clears a selection.
- Bold on a whole heading writes it inside the heading, and copying from the middle of bold text never carries half a marker. Shift-arrow selections step over a list's hidden bullet.
- A folded heading opens whole when the caret goes into it. After rotating or resizing the window, the line you were typing on stays on screen.
- A double tap on a link selects its word instead of opening it.
- Holding a block near the top or bottom of the screen scrolls the note, and an item dropped among another item's children nests under it. Delete after Turn into removes the blocks you selected, and deleting the last block leaves no empty line.
- The [[ suggestions wait until a word is fully composed, offer "New note" when no note matches, and the link command inside a link edits its words instead of nesting a second link.

## 0.3.5 (2026-12-11)

### Fixed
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

## 0.3.4 (2026-12-10)

### New
- See what your agents wrote while you were away. When Claude, ChatGPT or another agent changes your notes through Kore Cloud, today's page opens with a short summary ("Claude edited 2 notes and added 1."), and the lines they wrote carry a small mark with who and when. Tap Why to read the reason the agent gave, Keep to accept it, or Undo to put the note back as it was. See changes lists every note they touched.
- Hold a word while reading and a lens lists the notes it could mean, with their type and folder, plus a new note by that name. Slide onto one and let go, or tap it: the word becomes a link, no brackets typed. Slide along the line first to take in more words. Hold and carry upward instead and the line moves, as before.
- On Daily, hold any line, heading or list item, not only a task, and drag it onto a day of the week: it moves into that day's note. While you carry it, the top reads "Move to Fri, Dec 11" and the day under your finger fills and grows to catch it. Undo puts it back.

## 0.3.3 (2026-12-10)

### New
- Paste from a web page, Mail, Notes or a document and it keeps its shape: headings, lists, checklists, bold, italic, code and links arrive as your note's own text, not as one flat paragraph.
- Copy from a note into Mail, Messages or Notes and it arrives formatted: no stars, hashes or brackets. Pasting back into Kore gives you the original note text.
- Note text follows the iPhone's text size (Settings, Display & Brightness, Text Size), and Kore's own size setting scales with it.

### Faster
- Typing is faster in long notes: each key now takes about 4 ms even in a note of 200,000 characters, about four times less than before.

### Fixed
- Dictation and Japanese or Chinese input are left alone while you speak or compose; the note restyles once the words are in.

## 0.3.2 (2026-12-10)

### New
- Select words and the keyboard bar turns into format tools: bold, italic, strikethrough, code, highlight and link. A tool lights up while the words have it, and tapping it again takes it off. The same tools are in the edit menu under Format.
- Link selection: select words, tap the link tool and a Link sheet opens with your words already in the search. Pick a note to make them a link to it, or paste an address (a bare domain works) and pick "Link to web page".
- Type @ and a name to link a note, like [[.
- In the [[ and @ suggestions and in the Link sheet, every note shows its type's icon and a second line with its type and folder, so two notes with the same name read apart.
- Find and replace inside a note: More, Find in Note.
- With a keyboard: Cmd-B, I, E, K, Shift-Cmd-X and H for the formats; Option-Cmd-1 to 3 for headings, Option-Cmd-0 for text; Shift-Cmd-7, 9 and L for lists and checklists; Cmd-Return ticks a task; Cmd-] and [ indent; Option-Cmd-Up and Down move a line.
- Apple Writing Tools rewrites your words but leaves links, tags, code and properties alone, and never runs on a private note.

### Fixed
- A link whose words are its own address reads as a plain link. A saved YouTube moment is a pill with YouTube's mark, and a video in a list gets its moments after the list.

## 0.3.1 (2026-12-09)

### New
- Links read four ways, and you choose: a mention (a pill with the site's icon inside your sentence), a card, the real thing (a YouTube video or an X post as it looks there), or a plain link. Hold any link and pick "Show link as". The note's text stays plain Markdown.
- YouTube videos play inside the note. Scroll away and the video keeps playing in a small player in the corner; tap it to come back.
- Save moment writes the time you're at as a line under the video, ready for your words. Each saved moment shows as a chip on the video: tap it to jump there.
- X posts show the author, the words, the photo and the replies and likes.
- Paste an address on an empty line and it takes its site's look. Settings, Writing, Links sets the look for YouTube, X and other sites.

### Faster
- Card pictures and site icons are kept on your iPhone, so cards show at once and offline.

## 0.3.0 (2026-12-09)

### New
- Drag a task onto a day: hold a task on Daily and lift it, the week strip wakes up, the day under your finger swells to catch it with a tick, and letting go moves the task into that day's note. A glass Undo brings it back.
- Rest the task on the month name and the strip moves on a week at a time, to reach any day.

### Fixed
- Notes in cards, Pinned in Edit and Add to Pinned now sit on the same edges as every other screen.

## 0.2.10 (2026-12-09)

### New
- No lone "+" under a note's title: add a type from the ⋯ menu, a tag with # on the keyboard bar.

### Fixed
- Every screen lines up: one margin, cards with the same padding, icons in one column and text on one edge, section titles over the content they name (Apple's layout guidelines).
- Cards have no outline any more: their tone sets them apart.
- The Pinned hint on Notes lines up with the row it explains.
- Swiping a selected block away no longer leaves thin strips behind, and its highlight fades out instead of vanishing.
- Selecting a block on Daily with the keyboard open no longer makes the page jump: the block stays under your finger.
- A saved X post shows the author's photo once iCloud brings it to this iPhone, and their initials until then, never an empty grey circle.

## 0.2.9 (2026-12-09)

### Fixed
- Holding a block and dragging it down moves the block. It no longer opens search.

## 0.2.8 (2026-12-09)

### Fixed
- On an empty day, "Write about your day" sits on the first line under the day's title instead of over it.

## 0.2.7 (2026-12-09)

### New
- Selecting blocks feels smooth: a swiped block's highlight shows whole at once, and a ring beside it fills when the swipe has gone far enough.
- What's new: after each update Kore tells you what changed.

### Faster
- Typing in a long note is fast again: every key used to lay out the whole note.
- A note with properties no longer redraws itself over and over in the background.
- Sync stays quiet while Kore Cloud is down, and checking for changes no longer rewrites unchanged notes.

### Fixed
- Diagrams, HTML cards and embedded pages follow the page when you scroll.
- Today's calendar meetings show on the Daily page again.
- A note deleted on another device closes here instead of coming back when you type.
- No extra gap above a note's title.
- Lists say Today and Tomorrow again; the editor shows the full date.
- A meeting with no title becomes a note called "Meeting".
- Deselect a block by tapping it or swiping it again; tap the empty page to clear the selection.
- A note changed by sync while you read it keeps your place.

## 0.2.6 (2026-12-09)

### Fixed
- When Kore Cloud runs out of its free daily allowance, the Sync page says so in full.

## 0.2.5 (2026-12-09)

### Fixed
- Done tasks, tags, dates, callouts and tables look as they do in Kore on the Mac.
- A line written right under a list item stays inside that item.
- The fold arrow only shows on the heading you are on, or on a folded one.
- The month title on Daily stays centred.
- Sync waits longer between tries when Kore Cloud is down, and shows why.

## 0.2.4 (2026-12-09)

### New
- Each folder in a note's breadcrumb opens that folder.

### Faster
- Scrolling a long note keeps its place: no jumps, no blank lines.

### Fixed
- Undo works across the editor; /template no longer freezes; the # picker and /todo work as on the Mac.
- Text, line spacing and lists match Kore on the Mac.

## 0.2.3 (2026-12-09)

### Fixed
- Small fixes to the 0.2.2 note page.

## 0.2.2 (2026-12-09)

### New
- The note page shows the two nearest folders at the top, as on the Mac.
- Link previews as cards, and a steadier note page with its properties.

## 0.2.1 (2026-12-09)

### New
- Settings and Tasks laid out as on the Mac: pages you push into, an Inbox group, dates on the right.

## 0.2.0 (2026-12-09)

### New
- Note page, Notes home and filters match Kore on the Mac.
- The Daily header keeps the month readable; headings fold.

### Fixed
- Kore Cloud sync handles very large notes.
