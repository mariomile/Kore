# Kore

Kore is an offline-first, Markdown-backed note-taking and personal knowledge workspace.

## Language

**Tag**:
A `#tag` assigned to a note to classify it. Every tag starts as a lightweight label and can optionally carry an icon, properties, a template, a default folder, explicit inheritance (`extends`), and saved views.
_Avoid_: Supertag, category, label

**Type**:
A tag under `type/` (such as `type/project`) that says what a note is. It carries the schema: properties, template, default folder and saved views. The UI lists types in the sidebar and as a table. Folders say where a note lives; types say what it is.
_Avoid_: Class, kind, supertag

**Vault**:
The folder of Markdown files Kore opens: the user's notes, plus the rebuildable `.kore/` directory. Always "vault" in the UI; "Graph" names only the visual view.
_Avoid_: Graph (for the folder), workspace, library

**Sub-tag**:
A tag nested under a parent tag with `/` (such as `#book/sci-fi`). A note carrying a sub-tag belongs to every ancestor tag and inherits their properties automatically.
_Avoid_: Nested type, child category

**Property**:
A structured key-value fact stored on a note, either declared by one of the note's tags or carried directly on the note.
_Avoid_: Field, attribute, metadata

**Folder**:
A directory on disk where a note's Markdown file lives. Folders organize physical storage independently of tags; a tag may optionally specify a default folder for newly created notes.
_Avoid_: Notebook, space

**Page**:
A bullet of a note whose first line ends in a hidden `^page-…` id. It stays in that note with the lines under it, shows as a card, and opens where it is, under its title, or full size, by zooming into it.
_Avoid_: Sub-note, sub-page (in the UI), embedded note

**Collection**:
A reusable saved selection of notes across one or more tags, relations, or explicit includes and excludes.
_Avoid_: Database, smart folder

**View**:
A presentation of a tag's notes or a collection (table, board, calendar, gallery, timeline, or list) with its own sort, grouping, and filters.
_Avoid_: Layout, lens

**Live page**:
An HTML file in the vault, marked `kore:page`, that an agent wrote and Kore opens as a page over the user's notes. It asks Kore for notes through a fixed set of questions, stays up to date by itself and has no network. Lists, search and chat call it "Live page"; words inside it, or about the one on screen, just say "page".
_Avoid_: Page alone in a list (a **Page** is a bullet), view (a tag's or a collection's presentation), dashboard, widget, app

**Mention**:
An inline `#tag` written inside prose. It appears in the tag's mentions without assigning the tag or its properties to the note.
_Avoid_: Inline tag, body tag
