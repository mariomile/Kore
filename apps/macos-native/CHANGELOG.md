# Kore for Mac: what's new

One section per version, newest first: `## <version> (<YYYY-MM-DD>)`, then
a `> ` headline, then the changes under `### New`, `### Faster` and `### Fixed`
(only the groups it has), one `- ` line each. The update card shows the
headline and the release's picture, `WhatsNew/<version>.jpg`. In What's new a
`- **[Icon] Title:** one line` item (Icon is a Kore icon name) with pictures
made by `scripts/whats-new.py stage` gets a page of its own, up to four per
version; every other line is on the last page. Plain words for the person using
the app.

## 0.2.65 (2026-12-31)

> Tables stay tables, and blocks move the way you see them

### New
- The chat says what the AI does in plain words, with the logo of the app it uses: "Read Project Atlas", "Using Linear".
- The notes the AI reads come in as cards while it reads them.
- Tick a task and its check draws itself. In Tasks the line goes through its words, the row leaves after you have seen it and the count rolls to the new one.
- Pull a selected picture by its right edge to resize it. It rests at a third, half and all of the page; `⌥⌘+` and `⌥⌘-` do it from the keyboard.
- Change a tag's view and the titles go to their new place, so you never lose the note you were looking at. From a table to a grid it opens where you were. `⇧⌘]` and `⇧⌘[` go through the views.
- Drag the types in the sidebar into the order you want. It is the vault's, beside your pins.
- Close a folder or a tag in the sidebar with the arrow that shows on its icon, or with ← and → from the keyboard.
- Every table in a note shows its rows and columns, the empty ones too, and `/table` starts with three rows.
- Point at a table to change it by hand: click the mark in a header to sort by that column, drag a row or a column to its place, press + to add one, pull the corner to make the table bigger or smaller. Words are never pulled away, and each is one Undo.
- Tables have a menu too: right-click in a cell, or Format > Table. `⌥⇧↑` and `⌥⇧↓` move the row, `⌥⇧⌘←` and `⌥⇧⌘→` the column.
- Type `/` and see everything a note can hold, in groups, with what each one makes drawn beside the list: a table, a callout, a type's view, your own templates. `⌥↑` and `⌥↓` go from group to group.
- `⌘`-click on a link opens the note beside the one you are in. Settings > Writing makes it another tab instead.
- In Focus mode the window steps back while you write: after a few letters the sidebar and the buttons fade, and nothing moves. They come back with a shortcut, or when you reach for them. Settings > Writing turns this on outside Focus mode too.
- Drag along the foot of a note's Version History and watch the note go back and forth, word by word, with who wrote each version over it. ← and → go one at a time, `⌘↩` restores it, and Undo brings today back.

### Fixed
- The arrows select a picture, a diagram, a formula, a view or a note in the page whole, instead of opening what is written under it. Return opens it, Esc lets it go, and letters go under it.
- A table you click stays a table. Its pipes and marks no longer come back on the row you write in: the caret goes among the words of each cell, line by line, also in a table that scrolls sideways.
- Move, drag or duplicate a title and everything under it goes along. It passes the whole section beside it.
- A block moves up and down past a whole list, and the first and last item can leave theirs. The empty lines between blocks stay as they were.
- What you pick in a block's menu leaves the caret where you were writing.
- With a block selected, the up and down arrows go to the one beside it, and Shift with left or right gives one back. Esc selects a block also in one opened full size: ⌘⇧, goes back out.
- A `|` typed in a cell stays in it, and what changes a table keeps its alignment, its indent and the spaces in its cells.
- Tab in a table's last cell makes a row, and copied items paste at the depth of the line they land on.
- When an answer stops, the chat says why and what to do next. What the model wrote is under the pointer.
- A note left open in another tab comes back to the line you were reading, also after sync or an agent made it shorter.
- Turning a line into another kind of block no longer leaves two lines under it written one over the other.
- Remote access ends with Kore, also after a crash or a force quit, and starts again with it.
- VoiceOver reads the words of every line in Activity.

## 0.2.64 (2026-12-31)

> A note never goes blank while agents or sync write in it, and Kore stays quick when they write many

### Faster
- Kore stays quick while your agents, another app or sync write many notes at once, even with Tasks or All notes open in other tabs.

### Fixed
- A note no longer goes blank when sync or an agent writes in it while you read its end, and the line you are reading stays where it is.
- Clicking beside a saved X post selects the post, and the caret no longer lands far from the click.
- The caret stays on its line while the page scrolls.
- Changing a property of a long note, or undoing it, leaves the page and the caret where they are.
- macOS's spelling suggestions never go into a note by themselves.
- A board, calendar or timeline in a note ends with its cards, with no empty room under them, and the text below it stays put when the note opens.
- An open note shows what an agent or sync wrote in it, also when many notes change at once.
- A note saved again right after sync took it away keeps its place in your lists.
- Undo of what an agent renamed gives the note its old name back and leaves no copy in the Trash. Put back leaves none either.
- An open block stays the one you opened, also when an Undo or sync changes the text around it or another block starts with the same words.
- A block you drag stays where it was if the note changed meanwhile, and one dragged to another note never ends up in both.
- Settings pages open at their top, and Connect Agents > Advanced fits a small window.
- The menu of a view in a note has a name for VoiceOver.

## 0.2.63 (2026-12-30)

> A type's views inside your notes, and what each agent did, session by session

### New
- Put a type's view in a note: type `/` and the type's name, or pick Show in a note from the type page's menu. Change the view in one place and it changes wherever it shows, with Undo; Change only here keeps it apart. Update Kore on your Mac and iPhone before you put views in notes.
- Views have an order: drag the tabs, and the first one opens with the type. Double click a tab to rename it, and find any view with ⌘K.
- Remove a type from its menu, with Undo. Its notes, tags and values stay as they are.
- **[History] What each agent did, and why:** Activity goes session by session, line by line. Undo one session and what you wrote stays; Put back returns it.
- Live pages have a list of their own, in the sidebar's ••• menu and with ⌘K. Right-click one to rename it, pin it or move it to the Trash, with Undo.
- Right-click a canvas to rename it, move it or put it in the Trash. Links in your notes follow.
- A personality can change its model after you made it, and goes to the Trash with its memory, with Undo.
- Take back the permission of the vault's memory script: Settings > Connect Agents > Advanced, Stop allowing.
- An agent with its own key either reads, or reads and writes. "Propose changes" is gone, because what it proposed had no place to be accepted: an agent set to it now only reads.
- **[TableView] Wide tables scroll sideways:** a table with more columns than fit keeps its words whole. Move it with two fingers on the trackpad or with its bar; it follows the caret and Find.
- Settings say how many Granola meetings are in your vault.
- The download opens on a night sky with Kore and Applications: drag one onto the other.

### Faster
- All notes, when it shows cards, and Tasks scroll smoothly.

### Fixed
- What an agent writes in the open note right after you stop typing always shows.
- A click low in a long note no longer moves its text away under the page.
- The formatting bar no longer waits at the top of a note you come back to.
- Backlinks and the Graph no longer go empty when Kore's own index is deleted while the app is open: Kore builds it again.
- Tables written without outer pipes, with a named link or with a line break in a cell show as tables in a note too.
- Columns set to the center or to the right are drawn there.
- Columns stay in line beside code, days, links and tags.
- The arrow beside the notes under an answer goes away at the last card.
- A link's preview no longer shows a blue ring.
- A heading's arrow comes as soon as you indent something under it.
- A diagram, a formula, an embed or a view shows as its card with the caret on the line under it, also right after you add it.

## 0.2.62 (2026-12-29)

> Tasks you share with your agents, and smooth scrolling in full screen

### Faster
- Scrolling in full screen is smooth on a 120 Hz screen.

### Fixed
- Back in a chat you left halfway, typing goes on after your words instead of replacing them.

## 0.2.61 (2026-12-29)

> Tasks you share with your agents, and headings that indent under a bullet

### New
- **[Checklist] Tasks you share with your agents:** every row says who has it, and a filter shows yours or an agent's. Open one to approve it, send it back or hand it over.
- Tasks lists what has a person, a date or a priority, and what you write in a day. Old checkboxes stay in their notes, one filter away.
- **[Heading] Headings that open and close:** an arrow beside each one. With words, quotes, tables and pictures, they also indent under a bullet, a number or a task.
- **[Note] Pages open in their note:** the arrow shows a page where it is. Pick several blocks and Page puts them all into one.
- The chat's answer appears whole, with cards of the notes it read under it, and the page stays still while you read.
- A chat opened on a note is about that note. Take it off with one click.
- Write while the chat answers: Return sends, Esc stops the answer.
- Ask the chat for a live list of notes and it puts one in the note you are writing.
- The X and Readwise types show their real logos wherever a type has an icon. Any type can pick them, and Remove icon brings the logo back.
- Chat keeps what you were writing. Leave a chat halfway through a message and it's still there when you come back.
- A type opens on its first view, and going back from a note returns to the view you were on.
- Fields you hide in a saved view stay hidden on every device.
- A list of notes inside a note can be a timeline.

### Faster
- The sidebar opens and closes without dropping frames.
- All notes and a new split come up sooner.
- Search and notes you go back to open with a shorter pause.

### Fixed
- A link's preview now shows every time you rest the pointer on it, and a link's first letters answer the pointer and a click too.
- Activity, Insights, Bases and Tasks stand in the middle of a wide window, like your notes.
- Version history fits a narrow window or split: its versions open from the date over the note.
- In a narrow pane, the Graph shows its words whole.
- Pressing Up from an empty line under a long callout or paragraph now puts the cursor on its last row, not at the end of the row above.
- Drag the handle of one of several selected blocks, and they all come along, in the note, into another one or onto a day.
- Items moved together stay the only ones selected when their numbers change.
- After you move an item of a list, the next letter goes in its words, and Undo puts the caret back where it was.
- Type a number or a task's box in a bullet, then Undo: no typed letter stays behind.
- The bar for selected words stands right under them, and is never cut at the window's edge.
- The window is named after the note in front.
- Daily notes left open overnight shows the new day in the morning, and never changes day while you write.
- The chat no longer stops when many connectors are on.
- The ChatGPT chat answers also when all your attachments are in private notes.
- Steps in the chat read in plain words, and a failed one says why when you point at it.
- Kore Cloud updates by itself while Kore stays open, not only when you open it.
- Kore's menu bar icon no longer redraws over and over with a second display connected, which could make the app stop for moments.
- Kore no longer risks closing by itself after you open another vault while the first one is still loading.

## 0.2.60 (2026-12-27)

> Pages made of your notes, a Graph you can walk, and collections to use again

### New
- **[Sparkles] Live pages:** ask the chat for a page made of your notes, then correct it in words. It follows your notes as they change.
- **[Graph] A Graph you can walk:** your vault in groups of linked notes. Click one to go in, or put a note at the centre and add, name or remove its links there.
- **[TableView] Reusable collections:** define a collection once and show it in any note.
- **[GithubMark] Open a vault from GitHub:** open a vault you keep in a GitHub repository. It stays in sync.
- Notes and the chat are a step bigger at every text size. For the size you had, pick Small in Settings > Appearance.
- Let a live page act, and you tick a task or change a property from it, with Undo. It asks you first, can't reach the internet and never sees a private note.
- Share a live page as it stands: a PDF, a web page or an image.
- Pin a tab from its right-click menu. "Close all" and "Close other tabs" leave it open.
- Every page of Kore opens from the sidebar's ••• menu, ⌘K and ⌘P.
- Select several notes in a reusable collection: set a property on all of them, or remove them together.
- Types can build on other types: a note has the properties of both.
- Allow and update the vault's memory kit from the Memory page.
- An agent's personality can have a model of its own.
- See and change a property's key.
- Give a new canvas a name and a folder as you make it.

### Fixed
- A click right after the properties open or close no longer parts a line from the ones under it.
- Exported HTML stands alone: tables, pictures and formatting are all in the file.

## 0.2.59 (2026-12-27)

> Scrolling is smoother, and the text moves with the properties

### New
- **[Globe] Web pages in a note:** a page pasted as an iframe is a card with its title, and Show loads it there. Nothing loads before.
- An HTML embed is as tall as what it holds, up to two thirds of the window.

### Faster
- Scrolling a note is smoother, and cards and link previews do less work.

### Fixed
- Deleting a large part of a note could, rarely, freeze Kore for good.
- Showing or hiding the properties moves the text under them smoothly, also in a note whose title is its first line.
- Shift-Down then Shift-Up gives back the block it just took, not another one.
- Deleting next to a table, or in one, never breaks its cells.
- A list item dragged before a paragraph no longer takes it in.
- Bold, italic, highlight and links over several lines go around the words of each line and cell, so the marks never show and a table or list keeps its shape.
- Typing the first letter in a new pane's search no longer empties the list before the results come.
- What an agent changed far down a tall table, callout or code block shows its mark beside it.
- Links to PDFs with spaces, parentheses or # in their name open, and a PDF that isn't in the vault says so instead of making an empty note.
- The month keeps your place when you visit another tab, and Esc closes it there too.

## 0.2.58 (2026-12-27)

> Lists hold lists, and Kore no longer stops for a moment while an agent writes

### New
- **[List] Numbered lists inside bullets:** every level starts right under the words of the one above and counts by itself, and an item keeps its own text and code under it.
- Numbers typed in the text of an item become a real list, with the lines between them as the text of each.

### Faster
- A long note that an agent writes in all day no longer makes Kore stop at launch, at each of its writes or after a backup.
- Search by meaning saves only the notes you changed, not all of them.

### Fixed
- What another app writes in the same instant Kore saves or syncs a note stays.

## 0.2.57 (2026-12-27)

> The caret stands between two letters, and the arrows move it

### Faster
- A note that many others link to types and scrolls about twice as fast.
- Typing in a long table restyles the row you are on, not the whole table.

### Fixed
- **[TableView] Wide tables keep their columns:** a table wider than the page wraps its words inside the columns instead of showing the raw pipes. Click, select, find and follow links in them as anywhere else.
- The arrows go from letter to letter on every line, also where it starts with bold words or a link, and from one table cell to the next.
- Typing or deleting beside bold, italic, code or a link never breaks it, and ⌘B at the end of bold words goes on plain.
- The caret stands before a letter, no longer over its edge.
- Shift with the arrows selects from a line's first word on, never the hidden marker before it.
- Typing or pasting over a selected block replaces that block alone: the next one stays on its own line.
- In a note with pages, deleting a word from a line's edge joins the lines, and the line keeps its words.
- The rows of a table stay where they are while you edit one of them.
- The menu of notes and tags opens only as you type, never when the caret passes over a link.
- Rename and the other small windows that ask for words always have the keyboard as they open.
- Leaving a zoomed block in a long note goes back to the line you were reading.
- Showing or hiding a note's properties leaves its title still.
- The graph has its tags' colours when it is the page Kore opens on.
- Kore's icon fills its place in the Dock, with no light frame around it.

## 0.2.55 (2026-12-25)

> What you type goes where you see the caret

### Faster
- Changing page, opening the sidebar and typing no longer slow down with the number of folders.
- Opening Kore on the same notes draws the lists once, not twice.
- A sync with nothing new writes nothing to the disk.
- Pictures and PDFs arrive up to four at a time.

### Fixed
- The chat's agents no longer see a private note as public when its properties are long, or when it is in the trash.
- The chat can no longer open the pictures and files of a private note.
- Words typed after moving with the arrows go inside the task, list, heading or quote, never before its marker.
- Tab and Shift-Tab move every item of a long selection one step together, with one Undo.
- A note picked in Quick Open is ready to type in, with no click first.
- The slash menu never stands on the words you type.
- Zooming into a block inside a folded one shows it.
- Return before the first letter of a title or a heading moves it down whole.
- Undo of a change made on a view's card leaves the card on the page, not its code.
- Words typed right after an Undo never land before or over a heading's, a list's or a task's marker.
- A selected post stays clean when another app is in front, and one under a list item has its room.
- Settings says exactly what Kore Cloud gets of a private note: its pictures and files, never its text.
- Words written while another device moves the same note go with it, instead of staying in a copy at the old name.
- Notes deleted on one device and edited on another keep every line and reach all your devices.

## 0.2.54 (2026-12-25)

> See who wrote what, without the colour

### New
- **[Bot] Who wrote each line:** a small grey logo stands beside what an agent wrote. Point at its lines to see who and when, and open it to keep, undo or read why.
- A note's menu lists the agents that worked on it this week, and its versions say why each change was made.
- What's new gives each new thing a page of its own.

### Fixed
- Menus show their icons again on macOS 27.
- Switches keep their size in dark mode.
- A date set after midnight is today's, no longer yesterday's.
- A note edited on two devices at once keeps its own name.
- What another app writes in a note while Kore syncs it stays.
- A long note stays at the line you are reading while you pull the window's edge.
- The caret is always there on a note's empty last line.

## 0.2.53 (2026-12-25)

> Kore answers while it reads

### Faster
- **[Search] Answers during a sync:** search, backlinks and saves no longer wait for the notes still being read. What Kore knows comes at once, the rest joins it.

### Fixed
- **[Notes] Nothing another app writes is lost:** a line another app adds in a note while Kore saves it stays.
- The caret stays by its words when another app or device adds a line above, and beside its letter in Arabic and Hebrew rows.
- What you pick from the slash menu lands under the block you are in, never inside a table or a callout, and leaves no empty bullet behind.
- After a search or a dialog the note has the keyboard back.
- A saved post shows X's own logo.
- The daily folder counts and lists its days.
- Two notes from two devices whose names differ only by capitals are both kept.

## 0.2.52 (2026-12-25)

> Every note is easier to find, and to get back

### New
- **[Search] Find a note faster:** All notes lists your notes by day, and ⌘K offers filters by name and marks the words you search.
- **[ExternalLink] Open with Kore:** open Markdown, PDF, HTML, canvas and image files from Finder where they are, and add a copy to your vault when you want it.
- **[History] Get notes back:** choose between two versions of a note, with Undo. Versions and Recently deleted read by day.
- **[Hash] A note shows its type's fields first:** what a note has beyond its type closes into one line, "3 not in Person". Open it to add a field to the type, or to take it out of the note, with Undo.
- Hide a field in the notes of one type, and see in Edit type what its notes already hold, ready to add.
- Your chats are listed by day, with a line of the last answer. Search in names and messages, and undo a Delete.
- Incoming backlinks show each note with its lines, and fold one by one.
- Kore starts in grey, and purple stays a colour to pick.
- In the Flat look a thin line parts the panes of a split tab, and you drag it to resize.
- A callout written `[!note]-` starts closed, and a click on its arrow opens and closes it.
- A PDF on its own line in a note shows its first page as a card. A click opens it.
- Menus use one name and one icon for each action, and every dialog looks the same.
- The day, week and month pages are calmer: meetings in one row under the date, and one card for what agents did while you were away.
- Settings is calmer, and sync says in one line whether everything is up to date.

### Fixed
- ⌘W closes the pane or the tab you are in, and ⇧⌘W the window.
- A checkbox in a note's properties answers wherever you click its row.
- A search with a filter shows only the notes that match it.
- A PDF opened from Finder has a clean top edge in dark.
- The caret stands where the next letter will be: between blocks, on an empty heading or quote, in a table.
- Up and down keep their column from block to block and inside tables.
- A block you move or delete leaves no empty line behind.
- Words you type without a pause are saved every two seconds.
- Copy or cut with nothing selected keeps what you had copied.
- A name you give a chat is no longer replaced by the automatic one.
- The small video player's Close button no longer covers YouTube's settings, and its bar is easier to read.
- A misspelt word inside a folded bullet or heading no longer leaves a red dot on the page.
- A post, callout or code block at the very end of a note keeps its full card.
- A picture or file renamed only in its capitals on another device no longer ends in the Trash.

## 0.2.51 (2026-12-24)

> Kore Native is now just Kore

### New
- **[Sparkles] One name, Kore:** this app is now called Kore. Your notes, settings, permissions and connected agents stay as they are, and the older app is Kore T.
- **[Chat] A chat that shows its work:** the composer glows while the AI answers, and one line says what it does now. The notes an answer rests on sit under it by title, one click away.
- **[TableView] A type's page, redrawn:** its table is calmer and easier to read, and Edit type lists the type's views, to add, name, move and remove.
- Claude Code in the chat can write your vault's notes, with Undo on each change. It never touches private notes, deletes nothing and writes nowhere else.
- A folder's filter finds notes by their text too, and search ranks higher the notes that hold your words close together.
- The Mac stays awake while an answer is being written, and Retry goes on from the steps already done.

### Fixed
- Rename or move a note or a folder and every tab, split and Back lead to it in its new place, and keep saving there. A note deleted on another device or by another app closes its page and Kore says so; words you had just typed are saved first.
- Links follow every rename and move: by name or by path, with their own words, to a heading or a block, in properties, tables and canvases, and pictures in a folder you move. A link to another note with the same name stays on that note.
- **[Undo] Every note has its own Undo:** a step never changes a note you are not in.
- Shift-Tab with part of a list selected keeps exactly your words selected, and Undo after a corrected word leaves no letters behind.
- The caret and the text stay where they are as you type between blocks, pick a list or move with the arrows.
- A note's properties are there when you come back to it, and in both halves of a split.
- A long note stays at the line you are reading when the sidebar, a split or the window changes its width.
- Words you type or paste right above a divider, a table or other text stay a paragraph of their own in Obsidian and other Markdown apps too.
- Bold, italic and link keys on an empty line under a list keep the caret between their marks.
- Quitting right after you type no longer leaves Kore stuck.
- A chat answer survives a dropped connection.
- A type's timeline names the month and the days it shows.
- VoiceOver names every button of a type's page and of Edit type.

## 0.2.50 (2026-12-23)

> Your notes hold together, whatever you type or open

### New
- **[Calendar] Drop a block on a day:** drag a block by its grip and the coming weeks show in the sidebar. Let go on a day, there or in the calendar, and the block moves to that day's note.
- **[Link] Show link as:** right-click a link to make it a mention, a card, a preview or a plain link.
- Click a #tag in a note to open it. On a day, the click can also turn the line into a note with that tag.
- Right-click Back or Forward to pick from the pages behind and ahead.
- The trackpad taps as a block you drag finds each new place.
- An answer about selected text has Retry, with the same model or another.

### Fixed
- **[Note] Everything in its place:** title, properties, text and backlinks keep their order and never cover each other, with empty lines, with properties shown or hidden, with backlinks open.
- **[List] Properties on one line, under the keyboard too:** every row has the same height with its value beside its name. Tab and the arrows go from value to value, Return opens a picker, Esc puts back what was there.
- Titles stay as you wrote them: macOS no longer swaps a name in the title for its own guess when you click or use the arrows. Its guesses are still one right-click away.
- Incoming backlinks open and close in one movement: closed, only their line stays. On this day and Unlinked mentions move the same way.
- A long property name ends before its value instead of running over it, and a date Kore can't read shows as you wrote it, not as "Empty".
- A property only this note has keeps its row when you clear it, ready for another value.
- A date is picked on Kore's own calendar: weeks start on the day you chose in Settings, the arrows walk the days, Return picks.
- Deleting back from the start of a note never reaches its hidden properties, and their raw text no longer shows over the title when you type right under it.
- The folder where a type keeps its notes lists its PDFs, pictures and other files too, and so does every folder's list.
- A large preview of a web page shows its picture.
- A date that shows its year sits fully inside its grey pill.

## 0.2.49 (2026-12-23)

> Safer notes: Trash, Undo and renamed notes

### New
- Pinned daily notes show in Pinned with your other pinned notes, and a day's ••• menu can pin or un-pin it.

### Fixed
- **[Trash] Move to Trash:** the note, file or folder leaves its page and its tabs at once and Kore says so. A note or a file comes back with Undo, to the page you were on.
- **[Undo] Undo and Redo are saved at once:** before, the file kept the undone change until the next key, and closing the note first lost the undo.
- **[Notes] A change of capitals in a note's name:** synced from another device, it no longer moves the note to the Trash.
- A note's card shows its picture right after Kore opens too.
- Editing the words of an X post no longer shows a grey patch behind its name.
- Search (⌘K) takes what you type right away, also after a click in the note.

## 0.2.48 (2026-12-23)

> See what is in every note, and let an AI app in with one click

### New
- **[LayoutGrid] Cards show what is inside:** in All notes, PDF pages, pictures, boards, tables, web pages and videos draw on their cards, in one stream with your notes.
- **[Bot] Let an AI app in with one click:** Kore shows its number, you click the same one, done.
- **[Search] Find in the note:** ⌘F has Kore's own bar, with how many matches there are and which one you are on. Its arrows, Return, ⇧Return, ⌘G and ⇧⌘G open the page or the folded section that hides the next match.
- **[Chat] A quieter AI chat:** choose which models the menu shows, how hard each one thinks, and the default for new chats.
- X posts are closed blocks: a click opens the post on X, a click on a photo shows it full screen, and its grip or a right click moves it, copies its words or edits them.
- Type [[ or # while writing a task to link a note or add a tag, link a day to set its due date, and press ⇧⌘E for the filters.

### Fixed
- Hiding or showing a note's properties moves the text smoothly with them, and On this day opens into view and closes in place.
- Tables in a chat answer draw as tables, and each step keeps its own paragraph.
- Bold inside italic, and italic inside bold, draw as both.
- A task with a post or a picture in it reads as words, and a wrapped task shows every line while you edit it.
- Two fingers across a wide board in a note move the board, not the note.
- VoiceOver keeps its place on a post, a picture, a task's box or a page card in a note.
- Move up no longer pushes the first line of a note into its hidden properties.
- Escape closes Settings or a dialog even with the caret in a note, and nothing typed over them lands in the note.

## 0.2.47 (2026-12-23)

> Lock from AI now locks the day you are on

### Fixed
- **[Lock] Locking a daily note:** Lock from AI, or a private link, on a day's page no longer changes the note you had open before.
- In Settings, what scrolls no longer shows through the page's title.
- The small video player's Close button no longer covers YouTube's settings.
- An automation's event menu shows its longest option whole, and its card stays inside the page.
- Undo on an agent's mark inside a page lights up under the pointer.

## 0.2.46 (2026-12-23)

> Your canvases, edited in place, and more ways to ask your AI

### New
- **[Info] Turn into has Callout:** one click puts a block in a callout, and Text or a list opens it back.
- **[BoardView] Edit a canvas:** select cards and arrows to colour, shape, resize or delete them, pull an arrow from one card to another, and undo any of it.
- **[Bot] More ways into your AI:** sign in to ChatGPT, Claude Code and Codex from Settings, or chat through the Cursor CLI, which only reads.
- **[Image] Photos and files in the chat:** attach them or paste them into the message.
- Choose the transcription model for each provider.
- Your own MCP servers can join the chats you send, one switch per vault. Automations stay on Kore's tools.
- A smooth caret that glides as you write, on or off in Settings.

### Fixed
- The block handle stands beside a card, not over its icon.
- On a canvas, two fingers pan and ⌘-scroll or a pinch zooms where the pointer is.
- Long options, menus and dialogs no longer lose their left side.
- The sidebar stays whole at every width: pages with no room move into a ••• menu, and pulled past its narrowest it closes to the strip; the same edge opens it again. Its icons line up on one axis, in full screen too.
- The window buttons stay in place when the theme changes, and a note's title no longer draws over its text.

## 0.2.45 (2026-12-23)

> Pages inside your notes, as cards you open in place

### New
- **[Note] Pages inside a note:** `/page` or ⌥⌘P turns a line and what is under it into a page. It stays in the note as a card; click it to open it in place, and what you write there stays in it.
- **[FolderMove] Move to a note:** ⇧⌘M sends the line, section or list item you are on to another note.
- **[Bot] Agents, live in your note:** a capsule says which agent is writing and undoes it; its lines arrive marked, and it can open a note for you.
- **[PanelLeft] Your sidebar, your order:** drag pages, shelves and pinned notes where you want them, or hide them.
- Semantic search for your agents without the old app: Settings, Vault downloads its model.
- Video, audio and YouTube play inside the note.
- Similar notes open in a split of their own (•••, or ⌥⌘S), and unlinked mentions have a Link button.
- Tasks from the keyboard: arrows and ⇧ select, M moves to a project and section, ⌘↩ completes, several at once with one Undo. Click a task to edit its words in place.
- Restore a backup of the old Kore app, with its chats and automations; your settings come over once.
- A new icon for Move: a folder with an arrow going in.
- Chat replies show the notes they read, and the chat lists them all.
- Choose which calendars the daily page shows, and add an Apple contact's email and phone to their note.

### Fixed
- `/page` no longer makes a separate note.
- Two fingers across a wide board inside a note move its lanes and no longer leave the note.
- Delete at the end of a line brings the next list item up without its marker.
- A note with an accent in its name stays one note in Kore Cloud.
- Diagrams, formulas and HTML embeds show on macOS 27: they took their room and stayed blank.
- A picture, callout or table on the first line of a note keeps its room, instead of sitting over the title.
- ⌘F finds in the note, ⌘G and ⇧⌘G go to the next and previous match: the Edit menu had no Find, so the keys did nothing.
- With a split open, a note picked in the palette opens in the pane you were in, not in the one under your click.
- Restoring a backup says where the vault went.
- VoiceOver reads the menus that show only an icon.
- On macOS 27.3, what shows under the pointer on a page works again: the outline, row highlights, a mention's Link, a graph's names, the × of a saved search.
- The palette keeps saved searches in sight, above the recent notes.

## 0.2.44 (2026-12-22)

> Chrome captures and your agents, without the old Kore app

### New
- **[Globe] Chrome captures:** pages you save with the Chrome extension land in your vault with their text and picture, straight into Kore Native.
- **[Bot] Your agents talk to Kore Native:** Claude Code, Codex and the others read and write your vault without the old app installed.
- **[Cloud] Git backup merges notes:** when two devices changed the same note, both versions are kept and listed for you to review.
- **[Code] Embeds:** a web page in a note shows its card, and HTML waits for your Show. Private notes keep both locked.
- Kore times itself while you use it and keeps the numbers on your Mac (Settings, About, Speed data).

### Fixed
- Undoing an agent keeps what you wrote since, note by note, and names any note it left alone.
- Files changed on two devices keep both versions, and a sync that would delete notes asks for each group on its own.
- A note too big for Kore Cloud is listed in Sync, never skipped in silence.
- The same note embedded twice in one note draws both times.
- Posts and earlier versions of private notes ask nothing of the web.
- Notes sent to Kore Cloud many at a time each keep their own answer.

## 0.2.43 (2026-12-21)

> Tasks with more than two states, and selected blocks as cards

### New
- **[CheckCircle] Task states:** right-click a task's box for in progress, deferred or cancelled. Chat, Quick Open and link previews read them too.
- **[Note] Footnotes and comments:** footnotes read as small numbers, and `%% comments %%` stay hidden until you edit them.
- **[LayoutGrid] Selected blocks are cards:** one per block, as on iPhone, with the same menu of actions.
- **[Cloud] Kore Cloud updates itself:** Native installs its newest version, also while Kore is open.
- kore:// links open Kore Native.

### Fixed
- Long property lists wrap and no longer push the other fields off the page.
- Selecting paragraphs with blank lines between them shows every one as selected.
- Callouts keep the same room under their last line as over their title.
- The window's traffic lights stay in place when a note opens.
- Peek Note from a link's right-click menu stays open: the small hover card no longer comes up over it.
- Links pasted into a private note, or shown in its Quick Open preview, never ask the web for their title or post.
- When GitHub's sign-in lapses, backup says to connect again instead of "out of reach", and the sign-in renews itself when it can.
- Notes changed while the Mac slept show up right after it wakes.

## 0.2.42 (2026-12-21)

> Steady 120 Hz, and diagrams in your notes

### New
- **[Activity] Steady 120 Hz:** animations hold the screen at its top rate while anything moves, so scrolling and transitions stop dropping to 60.
- Mermaid diagrams (every type, charts included) and ```math formulas are drawn in notes, as in Tauri; click one to edit its code.

### Faster
- The Tasks page opens in about half the time: only a ticked task animates.

### Fixed
- Closing a tab no longer animates the page under it, and card hover fades a shadow instead of a blur.

## 0.2.41 (2026-12-21)

> A round of polish, and pages that load faster

### New
- **[Search] Cleaner search and Quick Open:** previews show posts and videos as words, and snippets leave out property lines.
- An empty week says so and offers to write today.
- Insights shows a full year of activity, labelled by month.
- All notes shows file icons and snippets long enough to read.

### Faster
- Icons draw once per size, so pages with many of them open faster.
- The backlinks list redraws only the rows that changed.

### Fixed
- Canvases open fitted to the window and never below 90 %.
- The Reopen pill goes away after 4 seconds or at the first key.
- Versions read at the note's width, and Open in… keeps its distance from the corner buttons.

## 0.2.40 (2026-12-21)

> A new AI chat, and force click to peek

### New
- **[Sparkles] A new AI chat:** a model menu with logos (Claude Code and Codex models, Apple Intelligence, other providers), the notes open in your split as context, starters, visual steps and cards for the notes it touched.
- **[Eye] Force click to peek:** force click a link to edit the note in a peek, ⌘↩ docks it in a split; right-click > Peek Note does the same with a mouse.
- **[ArrowLeft] Swipe back shows the page:** the previous page follows your fingers as you swipe back or forward.
- Force click a selection to link it, and the link picker can create a new note.

### Fixed
- Undo after moving lines to another note takes back exactly the lines that landed there.
- A note that can't be read is never written over.

## 0.2.39 (2026-12-20)

> Kore's own pickers, Canvases in the sidebar and While you were away

### New
- **[Tag] Pickers like Tauri's:** Add tag, select and status values and the tab strip's + open a Kore search with the choices under it, no more system menus.
- **[Layers] Canvases and the trash in the sidebar:** Canvases has its button in the top row, Recently deleted is a trash button beside Settings.
- **[History] While you were away:** today's daily says what your agents did since you last wrote, with See changes, Keep and Undo.
- **[Folder] Drag notes into folders:** from the notes grid onto a folder card or a sidebar folder.
- The type editor matches Tauri's: icon, rename, Suggest with AI, template and folder, views, builds on, convert.
- A property can hide in notes, and a note can hide its properties; the drawn title is editable.

### Faster
- Typing no longer redraws the properties at every key.

### Fixed
- Callouts draw lists with real bullets and no seams between lines.
- On this day opens its day or note in a new tab.
- Return after a folded bullet puts the new bullet after its hidden lines, and never splits a link that ends the line.
- A link pill at the start of a line sits on the text column, with the site's logo.
- Hover and the pointer no longer reach the page behind a dialog or Settings.

## 0.2.38 (2026-12-20)

> Folds, zoom and On this day that behave

### New
- **[Locate] Zoom into a folded bullet:** its lines show on the bullet's own page, and the breadcrumb starts with the day.
- **[Cloud] Kore Cloud keeps up:** an older Kore Cloud service is brought up to date on its own when the Mac starts syncing, as on Tauri.

### Faster
- The Tasks page draws its first frame sooner on a long note.

### Fixed
- **[CalendarDays] On this day closed is one line:** the days show only when you open it, without an odd animation, and their words read as text, not Markdown.
- **[List] Folding a bullet always hides its lines:** also with the caret on the bullet's own line, and what sits under the note moves with them instead of covering them.
- A rename, move or delete right after typing waits for the last words to be saved.
- Return after a folded bullet starts an open one.
- The pointer is a hand over a checkbox and over a bullet that folds.

## 0.2.37 (2026-12-20)

> Bullets that fold, tabs that stay, and notes full of pictures that keep up

### New
- **[List] Fold a bullet:** click the dot of a bullet with lines under it, or press ⌥⌘[ on its line, and they tuck away; the file keeps them, as on Tauri.
- **[History] Tabs stay:** the tabs and splits you had open come back when Kore starts again.
- **[CalendarDays] On this day, lighter:** one line under the note, like the backlinks, with each past year below it.

### Faster
- Typing no longer rebuilds the page around the note, its properties or its outline.
- A note with dozens of pictures stops laying itself out again as each one arrives.
- Opening a long list of incoming backlinks no longer stalls the window.

### Fixed
- With the tabs in the sidebar, the note starts at the top of the window, with no empty band above it.

## 0.2.36 (2026-12-20)

> Undo an agent's episode, and pick your own Quick Entry shortcut

### New
- **[Undo] Undo an episode:** Memory's episodes open their note, and Undo runs the vault's memory script to take back what the agent wrote.
- **[Bolt] Quick Entry shortcut:** Settings > Writing records the key combination that opens Quick Entry from anywhere.

### Fixed
- Drag a block into another note and the links to it follow, as with Move to note.
- An unreadable vault no longer empties semantic search, and a full disk no longer rewrites its index for every note.
- A base opens on the view you asked for, even while it reloads.

## 0.2.35 (2026-12-20)

> Replace across the vault, collections you can reshape inside a note, and the canvas toolbar

### New
- **[Search] Replace in vault:** Edit > Replace in Vault previews every match, leaves code, links and titles alone, and Undo puts the notes back.
- **[BoardView] Collections in a note:** an embedded view switches between table, board, grid and calendar, groups, hides columns, or leaves the note.
- **[NotePlus] Canvas toolbar:** add a note, a text card or a group from the bottom left of any canvas.
- **[GithubMark] Connect GitHub from the Mac:** Settings > Sync signs in and creates or picks the backup repository.

### Fixed
- Bases lists every Obsidian base in the vault, and Convert bases to type views turns them into tabs of their types.
- Memory has Import memories and Agent instructions to copy into other AIs, and opens USER.md and SOUL.md.
- Copy note path and Copy folder path, from the palette and the note menu.
- One attachments folder everywhere; voice memos land where new notes go.
- No line under the day's meetings, and a note's cover starts below the pane's corner buttons.
- Undo in Activity never writes over a note made since, and never moves a note to the trash before the restore worked.
- Local graph, the page menu and Quick Open's recents count links and notes without rereading the vault.
- Faster folder pages and semantic search; moving blocks keeps every link to them; a failed save can no longer lose the next edit.
- A canvas keeps its toolbar in view however large the board grows.
- Pictures sit as solid blocks (several on a line stack, Return or a double click opens them), links show as a pill with the site's icon, and the outline rail lights the current section.

## 0.2.34 (2026-12-19)

> Tags nest their sub-tags, as on Tauri

### New
- **[Hash] Tags as a tree:** sub-tags like #domain/product sit inside their parent in the sidebar; a click opens the tag and shows what is inside, and the filter finds any of them.
- **[Cloud] Your layout reaches the phones:** Kore Cloud gets this vault's daily folder, note names and folders, so a note made on iPhone lands where the Mac would put it.

### Fixed
- A page's buttons no longer slip under the split button in the top right.
- Tagging, renaming and removing tags follow the iPhone's rules: removing a tag leaves code and links alone.

## 0.2.33 (2026-12-19)

> Saved X posts read as cards, and tables act on many rows

### New
- **[Hash] X posts as cards:** a post saved as Markdown shows its author, date and pictures in one card, and a click on the author opens the post on X.
- **[TableView] Many rows at once:** ⌘-click or ⇧-click rows in a table, then tag, move, set a field or trash them all from the bar at the foot of the window.
- **[Sliders] Tables like Tauri:** drag a column's edge to resize it (double-click puts it back), and export the view as CSV.
- **[Calendar] Add event:** add a meeting to the daily from its pill, choosing whether it links back.
- Blocks move, indent and duplicate with their children (⌥⇧↑↓, Tab, ⌘⇧D), and a selection of blocks moves together.
- Filter the Folders list in the sidebar; Esc clears it.

### Fixed
- One pane's split and ••• buttons sit in the card's top right, and a split pane's header has no line under it.
- The daily shows an added event at once.
- Buttons inside floating pills and outlined cards take every click.

## 0.2.32 (2026-12-19)

> Checked on the real app before it ships

### New
- **[Lock] Key for your agents:** Settings > Connect Agents shows your Kore link and the key its sign-in asks for, with Copy for each.
- **[TableView] Tables like Tauri:** right-click a column to sort, freeze or hide it, and type a title in the last line to add a row.
- Tasks filters by group, tag and archived tasks, with the same choices as on iPhone.
- **[Image] Covers you can place:** change a cover by upload, link or drop, and drag Reposition to frame it.
- Chat answers can be copied or saved to a note, and a short notice says where things went.
- The vault menu in the sidebar lists recent vaults, Vault color, Reveal in Finder and Open another vault.
- Writing settings match Tauri's Editor: text size, daily notes, full-width notes and font.

### Fixed
- **[History] On this day scrolls:** the opened card on a short daily can be scrolled to its end, and it stays after you change day and come back.
- The Grid view of a type deals the same cards as All notes, all one width.
- New rows and new tasks take the keyboard as soon as they open.
- The pointer is the arrow over Settings and dialogs, and the top bar shows no page title when tabs are in the sidebar.

## 0.2.31 (2026-12-18)

> One look for every X post

### New
- **[Link] Pasted X posts are cards:** pasting an X link writes the same card the share sheet saves: the author, the words and the photos, kept in your vault.

## 0.2.30 (2026-12-18)

> Split panes with their own header, and pages that keep up

### New
- **[SplitRight] A header for every pane:** in a split, each pane shows its title with its own split, ••• and close buttons, so they never sit over the page.
- **[MoreHorizontal] Narrow panes keep their tools:** when a pane is too narrow for a page's toolbar, its filters and views move into a ••• menu.

### Faster
- **[Sparkles] Steadier sidebar:** opening and closing the sidebar no longer shifts the title bar or the panes.
- **[Sym-database] Lighter pages:** collections, the graph, card pictures and Memory do their reading off screen and stop as soon as you leave the page.

### Fixed
- **[SplitRight] No squeezed panes:** a split or a dropped tab that would leave a pane too small is refused instead.
- **[Sliders] No false "No matches":** a collection waits for its notes' properties before saying nothing matches.

## 0.2.29 (2026-12-18)

> No right sidebar: the note's details live in the note

### New
- **[MoreHorizontal] Everything in the ••• menu:** each pane's corner has a ••• menu with Ask about this note, Version history, Local graph, Add tag, Add a property and the note's actions.
- **[History] Version history over the note:** the note's versions by day, git and Kore Cloud together with who made them, a preview of each and Restore (⌥⌘H).
- **[Calendar] Events on the daily note:** the day's calendar events as pills under the date, and On this day as one folded card at the bottom.

### Fixed
- **[Notes] Write right under the title:** the hidden Add tag row under a title no longer takes the clicks meant for the first line.
- **[Check] Dividers:** a `---` line reads as a thin divider across the page, as in the other Kore apps.
- **[Link] One private link per note:** sharing a note twice while the first share is still running publishes it once.

## 0.2.28 (2026-12-18)

> Updates you can see, and tabs that drop onto panes

### New
- **[Sparkles] What's new, in the corner:** each update shows up as a card at the bottom of the sidebar. Click it to see what changed.
- **[SplitRight] Drop a tab onto a pane:** drag a tab onto a pane: the middle opens it there, an edge opens it beside.
- **[PanelLeft] Sidebar that moves with the page:** the sidebar and context panel open and close as one piece with the page, in a quarter of a second.

### Fixed
- **[Notes] Properties under every title:** a note with a blank line between its properties and its `# ` title shows Status, Tags and its type's fields under the title again.
- **[Lock] No more password prompts:** Kore Native keeps its own keychain items, so it stops asking for your login password.
- **[LayoutGrid] Pane corners in one line:** grip, split and close sit at the same height in every pane, clear of each page's own buttons.
- **[Check] No emoji icons:** notes and types no longer offer to pick an emoji as their icon. Icons already in a note still show.

## 0.2.27 (2026-12-18)

### New
- Move a pane: drag the six-dot grip in its corner onto another pane, and the half it would land in lights up.
- With the tabs on top, a split is one tab with the split mark and every pane's page, as in the sidebar.

## 0.2.26 (2026-12-18)

### New
- Split panes, as in Tauri: split any page right or down (the button in its corner, ⌥⌘\ and ⌥⌘⇧\), nest them as you like, drag the gap between two to resize and double-click it to even them out. A new pane opens on a launcher with search, the main pages and your recent notes. Each pane keeps its own back and forward, and the pane menu zooms, swaps, moves a pane to its own tab or closes it (⌘W).
- Open to the Right on the right-click menu of notes, folders, types, tags and the sidebar's pages, and ⌘-click to do the same.
- Updates arrive quietly: Kore downloads the new version on its own and shows an arrow next to Settings. Click it to read what's new and restart now, or let it install when you quit. After the restart, What's new opens once with the new version marked Just installed.
- The note's actions in the right sidebar, as in Tauri: pin, lock the note out of AI, share it with a private link, export it as HTML, and show who wrote each line.

### Faster
- All notes scrolls in 12 to 25 ms a step instead of about 70: its rows are drawn by AppKit.

### Fixed
- The text cursor no longer shows over Settings, dialogs and menus drawn above a note.
- The daily note and other pages no longer bounce sideways, or up and down when they fit the window.
- Icons line up with the first line of their text (the chat's error banner, task circles).
- The right sidebar's opener no longer covers the buttons in a page's top-right corner.
- A type's saved views scroll under a soft edge when the page is narrow instead of being cut.
- VoiceOver names every icon-only button.

## 0.2.25 (2026-12-18)

### New
- A pasted X post reads as the post, as in Tauri: the author’s face, name, handle and date, the words, photos and the post it quotes, also under a list item.
- A YouTube link saved as a preview shows the video’s poster with its title, channel and play button.

### Faster
- Scrolling Settings keeps up with the display: the panel’s shadow no longer redraws on every frame.
- Lists and Settings draw dates without making a new formatter for each row.

## 0.2.24 (2026-12-17)

### New
- Your own accent colour: pick any colour and Kore derives its hover, soft and text shades as Tauri does.
- Glass intensity (subtle, regular, strong) when Liquid Glass is on.
- Contacts in links: typing `[[` offers people from your Mac’s contacts, and picking one makes a person note with their email and phone (Settings, Connected apps, Calendar & contacts).
- Connect Agents, Advanced: install Kore’s skills for Claude Code and other agents, turn on remote access through Tailscale Funnel with a setup prompt, a token and a key per agent (read-only, proposes changes, or reads and writes), and copy the vault’s GitHub repository for agents in the cloud.
- Search by meaning in ⌘K, on this Mac with Apple’s own language model, with folders you can leave out.
- Text in images and PDFs is read on this Mac and becomes searchable, for new files automatically or all at once with Backfill assets. Private notes are skipped.

## 0.2.23 (2026-12-17)

### New
- A note's properties work as in Tauri and Notion: click any value to change it. Text wraps, dates open a calendar, select and status show coloured pills, links to notes show as note chips you can open, add or remove, and every field has its type's icon.
- Empty fields fold behind "N empty", and "Add a property" asks a name and a type (on a typed note the field joins the type).
- Sync matches Tauri: connect to Kore Cloud in one click when Kore already set it up on this Mac, or set it up from zero with a Cloudflare token. Add iPhone shows a QR code, other devices can be disconnected, and Settings shows Kore Cloud's space and the notes a paused deletion holds.
- Pasted links and files get their cards in the vault, as Tauri files them, with the page's text when you want it (Settings, Writing).
- Kore's built-in browser: links open inside Kore (Option-click opens them in your browser), with the search engine of your choice and a button to clip the page into today's note.
- Your notes show at once on launch and sync starts on them right away.

### Fixed
- The sidebar's top and the right sidebar's toggle sit where Tauri has them.
- No more red dot under the breadcrumb, and the caret never lands inside the hidden frontmatter.

## 0.2.22 (2026-12-17)

### New
- Pasting works as in Tauri: text copied from a web page keeps its bold, links and lists, a link pasted over words links them, a link on an empty line becomes a card, and a pasted picture is saved in the vault and shown in the note.
- Copying from a note carries its formatting to other apps.
- Typing `#` suggests your tags, `@` suggests notes, and `[[` also offers days such as "tomorrow".
- `![[Note]]` shows that note, its section or its block in a card under the text, updated as it changes.
- Search, backlinks and tags use the same on-device index as Kore Native for iPhone.

### Fixed
- Japanese, Chinese, dictation and accented letters typed with a held key keep their underline while you compose them.

## 0.2.21 (2026-12-17)

### Faster
- Tasks no longer works everything out again each time you open it, and Daily's right sidebar finds the day's note at once.
- On this day reads earlier years' notes in the background, so a day's page never waits for it.
- Tab titles and the right sidebar find a note at once, even in a vault with thousands of notes.

### Fixed
- The sidebar matches Tauri: in dark mode its background sits level with the page instead of looking lighter, and the Types, Folders and Library titles are small and grey, with Tauri's spacing.

## 0.2.20 (2026-12-16)

### Faster
- Going back to a page you just left is instant: Back, Forward, Daily and All notes come back already built, scrolled where you were, with the cursor where you left it.
- Opening and closing the month takes one frame.
- Tasks and Daily open up to three times faster and Graph nearly twice as fast, and the right sidebar fills in without holding up the page.
- Pages you are not looking at do no work: the graph stops laying itself out until you come back to it.

## 0.2.19 (2026-12-16)

### New
- Writing follows Tauri more closely: Return in a code block is only a new line, an empty nested item steps out a level, quotes and callouts go on to the next line, and Backspace right after a list, task, heading or quote marker takes it off whole. Shift-Return starts a new line inside the same item.
- Code blocks are coloured: keywords, strings, comments and numbers, by the language the block names.
- Code blocks read as one card, as in Tauri: the ``` lines show only while you write inside the block.
- Tables read as a grid, as in Tauri, and always fit the page, with the right sidebar open too.
- Tauri's editor keys: ⌘1 to ⌘6 for headings and ⌘0 for body text, ⇧⌘7, ⇧⌘8 and ⇧⌘9 for numbered, bulleted and checklist lines, ⌘] and ⌘[ to nest list items, ⇧⌘K to link a note.
- Typing replaces as in Tauri: -> becomes →, -- becomes —, and (c), 1/2, != , << and >> become ©, ½, ≠, « and ». Backspace right after puts back what you typed. [] and + at the start of a line make a task.

### Fixed
- Kore Cloud sync is safer and quicker, as on the iPhone: a deletion coming from another device is held until the whole pull has arrived, so 20 or more of them always wait for your yes; edits go up at once.
- A note with an odd line in its properties can no longer slip past `private: true`.

## 0.2.18 (2026-12-16)

### New
- A grip by each block: rest the pointer on a line and six dots show left of it. Click them for the block's menu (Ask AI, Turn into, Change list style, Outdent, Indent, Move up and down, Zoom in, Copy link to line, Move to note…, Duplicate, Delete), or drag them to carry the block, with what sits under it, to another line.
- ⌥↑ and ⌥↓ move the block under the caret past its neighbour, and a numbered list counts on.
- Links to a heading or a line: [[Note#Heading]] and [[Note#^id]] open the note on that line and light it up. Copy link to line makes such a link; the ^id stays in the file, out of sight.
- Move to note… sends a block, or a heading with its whole section, to the end of another note, and links to it follow. Undo brings it back.
- Callouts and collections read as themselves in previews and chat answers.

## 0.2.17 (2026-12-16)

### New
- Zoom into a block: ⌘⇧. shows only the heading's section, the list item with what sits under it, or the line under the caret, as a page of its own. A path above it leads back up; ⌘⇧, or Escape steps out one level. It is also in the right-click menu.
- Kore links work on the Mac: a day (daily/2026-12-16), a note by name (note/Project Atlas), ⌘K opened on a search (search?q=), and append, checkbox and task?text= add a line to today's daily note.

### Faster
- All notes opens about a third faster, and Tasks, All notes and Graph come back with their last lists drawn at once.
- The sidebar opens about a third faster: its folders and root notes are worked out once per change, not on every page change.

## 0.2.16 (2026-12-16)

### New
- Activity: what you and your agents changed in the vault, by sitting and day, each agent named. Click a note to see its history at that change, or undo a whole sitting when nothing touched its notes since.
- Renaming a tag shows what it will change before writing anything: notes, nested tags, bases, and a merge when the new name exists. Undo puts it all back.
- Settings > Writing > Links: how a link pasted on its own line reads, for YouTube, X and other sites.
- Settings > Vault > Search: Rebuild index, when results look stale.

### Faster
- Kore Cloud sends only the notes you changed, moments after you stop typing, instead of comparing the whole vault.
- Spotlight gets only the notes changed since the last launch.

### Fixed
- Kore Cloud holds deletions only when 20 or more go at once, the same rule on every Kore app. Fewer go through as usual.
- Attachments other apps change in the vault now reach Kore Cloud too.

## 0.2.15 (2026-12-15)

### New
- Tabs in sidebar (Settings > Appearance > Window): the open tabs list at the top of the sidebar and the tab bar goes, as in the other Kore apps. With the sidebar closed, a slim rail keeps search, the pages and Settings.
- Appearance redone: theme and colour scheme as small previews of the window, the accent as swatches, sizes as segmented pills.
- Folders in cards look like Kore for Mac's: folder cards with their newest notes peeking out, then note and file cards in columns.
- Graph laid out as in Kore for Mac: linked notes pull together, hubs are bigger and named first, labels never pile up. Drag to pan, pinch or ⌘-scroll to zoom, double-click to fit.
- Notes, folders and pages change as other apps write to the vault (Claude Code, Obsidian, Kore for Mac, git), and notes made while Kore for Mac was closed show at launch.
- Ticking a repeating task in a note adds its next occurrence, as in the other Kore apps.
- Every button shows its press; a done task and a column snapping back knock the trackpad.

### Faster
- Changing the accent or colour scheme redraws in place: Settings no longer jumps, and the window is not rebuilt (about 70% faster).
- All notes opens about 45% faster and Tasks about 40% faster on a 5,000-note vault.
- The month view opens without the stutter: lighter tiles, months kept once read.
- Every animation uses Kore Native's three springs, shared with the iPhone app.

### Fixed
- The sidebar opens and closes like Kore for Mac's: the column takes its width at once and its content slides in.
- A folder whose notes are all in subfolders shows them instead of "No notes here yet".
- Narrow month tiles show the day and its counts, never cut words.
- The note's title no longer folds the whole note.

## 0.2.14 (2026-12-14)

### New
- A note's tags and properties sit under its title, as in Kore for Mac, with "Add a property" and a quiet "Add tag" on plain notes.
- "Ask about this note", "Ask about this day" and "Ask about this folder" at the foot of the right sidebar start a chat about that page, right there.
- Local graph in a note's sidebar: the notes it links to and from, one or two steps out, with tags on request.
- Mondays show "Week 51 · Dec 14 – 20" over the date, which opens the week's note. A line under the date separates it from the day's note.
- All notes has a Show menu: everything, notes only, notes with no type, one type, or one kind of file (PDFs, images, web pages, canvases, bases). Files now appear in All notes.
- Previews in ⌘K and the sidebar show the note as written: headings, tasks, callouts, date chips, tags and links.

### Faster
- Search answers on every keystroke and note opens redraw less (shared with Kore Native for iPhone).

### Fixed
- Page titles in the notes toolbar are never cut down to dots on a narrow window.
- The notes table gives titles and types Kore for Mac's widths, so snippets have room.

## 0.2.13 (2026-12-14)

### New
- Collections embedded in a note (a `collection` block) show as a live table card with the type's rows. Code shows the block as typed.
- Calendar and Timeline views for types: a month grid of notes by date, and bars across weeks, months or quarters with a line for today.
- Tasks: type "tomorrow 3pm p1" in Quick Add and Kore sets the due date, time and priority. Filter by priority and due date, double-click a task to edit it, right-click for Due, Priority, Make a bullet and Delete.
- Note menu: Make private, Attach file, Copy deep link, Export as HTML, Open in New Tab and Open in New Window.
- Fold a heading's section with ⌥⌘[ and unfold with ⌥⌘]. Focus mode (⌃⇧⌘F) dims everything but the paragraph you're writing.
- The command palette has every command with its shortcut, and Help > Keyboard Shortcuts (⌘/) lists them all.
- Rename a tag everywhere, from the tag's page or the type editor.
- The type editor sets option colors, starting values, formulas, rollups and reverse relations, and the types a type builds on. Renaming an option updates the notes that use it; renaming a property offers to move the stored values.
- Settings > Vault converts an Obsidian vault to Kore's layout into a new copy, with a preview first.
- "Other AIs" is now "Connect Agents".

### Fixed
- Settings opens as a card over the window, as in Kore for Mac: the app stays visible under a light veil and the card appears in place instead of growing from below.
- Every dialog (type editor, shortcuts, What's new, task editing, versions, meetings) is the same card over the window, instead of a sheet dropping from the title bar.
- ⌘K no longer washes out the window behind it.
- Date format, week start and task reminders are one setting everywhere in the app.
- Saving a type keeps every line you didn't change.

## 0.2.12 (2026-12-14)

### New
- Properties in the right sidebar are editable: every field of the note's types shows, empty ones too. Tick a checkbox, pick a select or status, toggle multi-select options, choose a date on a calendar, type text or numbers in place, and add a new property.
- Images on a line of their own are drawn in the note (`![[photo.png]]` or `![](path)`, with a width when the embed gives one). Click the image to see the embed as typed.
- Table cells edit in place: text, numbers, links, dates and multi-selects, beside checkboxes and selects.
- Typing `[[` lists your notes as you type, newest first, with Create for a new name.
- Rename and move notes from their menu. Folders get New note, New subfolder, Pin, Rename, Move and Move to Trash on right-click.

### Fixed
- Saving a type keeps the colors of its options.

## 0.2.11 (2026-12-14)

### New
- Types: make a new one from the + beside Types in the sidebar, edit one from the gear on its page or its right-click menu, and turn a tag into a type from the gear on the tag's page. Name, icon, properties, their kind, options and the type a relation points at, then Save.
- Select text and a pill shows under it: bold, italic, strikethrough, highlight, code, Link and Ask AI. Link (or ⌘K) finds a note or takes a web address.
- Instinct wears its real logo in Connect Agents.

### Fixed
- Opening Incoming backlinks no longer jumps over the end of the note.

## 0.2.10 (2026-12-14)

### New
- Folder and type tables have no grid lines: a row shows hover and selection as a soft rounded tone.

### Fixed
- Choosing an icon no longer puts it on top of the note's title.
- After Add icon or a property change, the caret stays where it was, so the note's properties don't open as raw text.
- Opening Incoming backlinks no longer draws the list over the note's text.

## 0.2.9 (2026-12-14)

### New
- The design system now reaches every page: folders and types, chat, search, canvases, memory, library and files use the same lighter text as the rest of the app.
- Search (⌘K): sentence-case section labels, and the selected result is a soft grey row instead of a purple one.
- Folder and type tables: shorter rows with regular-weight titles.

## 0.2.8 (2026-12-14)

### New
- Kore's design system, applied across the app. Text is lighter. The sidebar, the page and the right panel line up on the same edges, and rows are 28 high.
- All notes: one line per note, so full titles fit, and the type shows as a quiet grey chip.
- The note's right panel: soft cards without borders. Properties show their real values: tags as chips, a status in its colour, a person as a link, a date in words and a yes/no as a box. Versions take one line each.
- Tasks: the title, the count and the buttons share one line. The views are chips, and a due date is a chip that turns red once it has passed.
- Daily: the date pill is flat, the day you're on is filled in the calendar, and the week fits on one line.
- Settings: the same rows as the sidebar, and the card is only as tall as its page.
- Appearance, Corners: Sharp, Small, Default or Round, for every card, row and button.

## 0.2.7 (2026-12-14)

### New
- Other AIs: Claude, ChatGPT, Grok and Instinct have an Add button. Claude opens its connector dialog with Kore filled in, ChatGPT and Grok open their page with your Kore link copied, and Instinct gets a message to send.

### Fixed
- A note changed somewhere else while you type no longer makes a copy. Edits on different lines merge. If the same lines changed, a prompt asks: Keep mine, Load theirs or Keep both.

## 0.2.6 (2026-12-14)

### New
- Personalities: give the chat a name and a soul, as in Kore. Each personality keeps its own memory in agents/<name>/ and reads who you are (agents/user.md) and the shared facts before it answers. Settings, AI in Kore, Personalities.
- Automations: Memory curator and Weekly review run on their own, daily or weekly at the time you pick, with the chat's engine. After three failures one pauses and tells you why.
- Tools (MCP): add the same MCP servers as in Kore; Claude Code and Codex use them in chat. Secrets stay in the Keychain.
- Prompts: select text and press ⇧⌘J for Kore's prompts (fix grammar, shorter, translate and more, plus your own). The answer shows in a card: Replace or Insert below.
- GitHub backup: if your vault has a GitHub remote, Kore commits a minute after you stop typing, merges, and pushes with the GitHub sign-in of the Kore app. Settings, Sync shows the last backup and Back up now.
- Continuous daily layout (Settings, Writing): every day one under the other, one scroll.
- Who wrote each line: lines an agent wrote get a soft wash in its colour for a day after the run, or always if you turn it on in Writing.
- Reminders for due tasks, and at 9:00 a note with how many are due today.
- Handoff: the note open on one Mac shows up in the Dock of your other Mac, ready to continue there.
- Appearance: interface and chat text size, row density, and a light tap when you flip a switch.

### Fixed
- Page titles across Tasks, Insights, Notes, Canvases, Graph and Memory share one size and weight.
- The right panel steps aside on pages where it has nothing to show (Tasks, Insights, Graph and others); the corner button still opens it.
- Link cards fill in as soon as their preview arrives, without reopening the note.
- The chat's "Settings" links open the Settings card again.

## 0.2.5 (2026-12-14)

### New
- Settings, redone the way Kore shows them: a card over the window (⌘,), eight pages down the left (Sync, AI in Kore, Other AIs, Connected apps, Appearance, Writing, Vault, About Kore), each section folding open and closed.
- Sync: where your notes stand, Kore Cloud with your devices and the space used, Sync now, and Export or Restore a backup.
- Connected apps: Granola and Readwise bring meetings and highlights into your vault as notes, as on the iPhone. Calendar access lives here too.
- Appearance: ten colour schemes, the same as Kore's (Ash, Paper, Graphite, Ink, Space, Midnight, Codex and more), Default or Liquid Glass, sixteen accents, note text Small, Medium or Large.
- Writing: Markdown syntax hidden, while editing or always; four fonts; three line spacings; start with a bullet; a bullet after a heading; date, week and time formats; where daily notes go; note templates; Quick Entry on or off.
- Vault: Show in Finder, Forget vault and Delete vault. About Kore: version, updates and how much memory the app uses.
- Rest the pointer on a [[link]] and a card shows the note it opens: title, opening lines, folder and when it changed. Click it to open.
- Drag the edge of the sidebar or the right panel to resize it; double-click the edge for the default width.
- On this day and Incoming backlinks start folded, as in Kore: folded backlinks show just the titles. Open one and it stays open until you quit.

### Fixed
- The right panel's button sits in the window's top-right corner, as in Kore, and the Ask bar at the foot of the panel is gone.
- Link cards and the / menu show under the line you are on, also on notes with a cover.

## 0.2.4 (2026-12-13)

### New
- Quick Entry from any app: ⇧⌘/ (or Kore in the menu bar) opens a small panel; Return adds the line to today's note, ⌘T makes it a to-do. The Kore window stays where it is.
- Kore in the menu bar: Quick Entry, New note and Today, always one click away.
- Spotlight: your notes show up in ⌘Space with Kore as the source; a click opens the note.
- Services: select text in any app, then Services > Add to Kore Today.
- Swipe back and forward with two fingers on the trackpad, as in Safari. The page changes the moment the swipe lands.
- Shortcuts and Siri: Add to Today, New Note, Open Today, Quick Entry.
- Share… on tabs and sidebar rows.

## 0.2.3 (2026-12-13)

### New
- Updates arrive on their own: Kore Native downloads new versions in the background and opens the new one the next time you start it. Settings, About, Updates has the switch and Check now; the app menu has Check for Updates.
- Shortcuts as in Kore: ⌘T Tasks, ⌘J Chat, ⇧⌘N new chat, ⇧⌘\ context panel, ⌃Tab and ⌃⇧Tab between tabs. A new tab is ⇧⌘T, and ⇧⌘G is Find Previous again.
- Right-click on tabs and sidebar rows: open in a new tab, close other tabs, duplicate, show in Finder, copy path. The Go menu lists Canvases, Memory, Insights and Recently deleted.

## 0.2.2 (2026-12-13)

### New
- Versions, with Kore Cloud on: every version of a note from any device or agent, in the right rail by day, with who wrote it and what changed. Click one to see it in the page, added words in green and removed ones struck in red, then go back or restore it. Restoring makes a new version, so nothing is lost.
- Recently deleted, above the vault in the sidebar: notes deleted on any device or by an agent, each back with Restore.

### Faster
- Switching tabs shows the page first; the right rail follows a moment later.
- Tabs you keep open are set aside rather than redrawn while hidden.

### Fixed
- Notes moved on another device no longer count as deletions in Kore Cloud.

## 0.2.1 (2026-12-13)

### New
- Motion, Kore style: the front tab's pill and the sidebar's selected button glide to where you click, buttons sink a little when pressed, hovers fade in, the search palette settles into place with its selection gliding under the arrow keys, and a ticked task fills, then leaves as the list closes up. The page itself still changes on the same frame.
- Liquid Glass preview: turn it on in Settings, About, Look.

### Faster
- Long notes style the part you see first and the rest in slices, so a huge note opens without a stall.
- Saving happens off the main thread, and only re-reads tags and links when they changed.
- Recent tabs stay ready, so switching back is instant.
- All notes scrolls on a native table, with rows reused as you scroll.
- Backlinks read only the notes that link to the page, not the whole vault.

## 0.2.0 (2026-12-13)

### New
- Canvases: every board as a preview card, a new canvas from the page or the palette, and each board drawn as on Kore for Mac.
- Type / in a note for the slash menu: headings, lists, callouts, tables, embeds, today's date, a picture, a new linked page or a template.
- Memory: your agents' sessions as episodes, and an overview of what they are working on, open loops, decisions and recent memory writes.
- Settings in Kore's pages: Sync, AI in Kore, Other AIs, Vault and About. Other AIs adds Kore to Claude Code and Cursor in one click and gives Codex its command.
- PDFs, web pages and pictures in the vault open as pages of their own. A web page runs sandboxed: it can't read your notes or reach the internet.
- Library in the sidebar: the skills, agents and memory files of Claude Code, Codex and your other coding agents, read-only.
- The palette runs commands too: type > for Today, Tasks, Graph, Chat, Canvases, Memory, a new note or a new canvas.
- What's new, from About Kore and the Help menu.
- Insights: your totals, a writing heatmap, the most linked notes and your top types.
- Pinch in on a daily note for the whole month: what you wrote, tasks done and notes made on each day.
- A weekly note opens with its seven days as cards.
- The day's side panel shows your calendar's meetings and On this day: the same date in past years and the notes you made on it.
- Obsidian bases (.base files) open as database pages, with their saved views as tabs.
- While Kore reads a big vault for the first time, the sidebar shows how far it got.

### Fixed
- Kore never sends a deletion to Kore Cloud from a partial read of the vault.

## 0.1.0 (2026-12-12)

### New
- Kore Native for Mac: the vault, Daily notes, All notes, folders, types and their saved views, tags, Tasks, Graph, Chat with Claude Code or Codex, and Kore Cloud sync, in a native Mac app.
