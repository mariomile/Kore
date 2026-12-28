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

**Task**:
A checkbox line in a note that Tasks lists: it has an assignee, a due date, a priority or an id, or sits in a daily note. What is known about it (details, comments) is the list nested under it.
_Avoid_: Todo, item, ticket

**Checklist**:
Plain checkboxes in a note, with none of those. They stay in their note.
_Avoid_: Task

**Assignee**:
Who has a task: an agent, written `@ada` at the end of the line, or nobody, which means the user.
_Avoid_: Owner, responsible

**To approve**:
A task its agent has finished and only the user can close, written `[?]`. `#approve` on a task is what sends it there.
_Avoid_: In review, pending

**Collection**:
A reusable saved selection of notes across one or more tags, relations, or explicit includes and excludes.
_Avoid_: Database, smart folder

**View**:
A presentation of a tag's notes or a collection (table, board, calendar, gallery, timeline, or list) with its own sort, grouping, and filters.
_Avoid_: Layout, lens

**Live page**:
A page an agent made from the user's notes, kept as an HTML file in the vault and opened inside Kore. It reads the notes each time it opens, and changes one only when the user presses something in it.
_Avoid_: Artifact, custom page, dashboard

**Mention**:
An inline `#tag` written inside prose. It appears in the tag's mentions without assigning the tag or its properties to the note.
_Avoid_: Inline tag, body tag
