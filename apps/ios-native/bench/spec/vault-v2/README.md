# Vault v2 on iPhone (approved by Mario 2026-12-07)

Same model as the Tauri app (branch claude/project-thread-xx76zr). Build it natively in Kore Native.

1. Words: only Note, Folder, Type. No "collection", "extends", "base", "Places". A tag in the top field/frontmatter (type/person) is the note's type; `#` in the body is a tag.
2. Notes tab home (ap0): search, "Pinned" (user-pinned folders, notes or types; Edit to reorder/remove; long-press a folder → Pin), then one row "All notes" with count.
3. All notes (ap2, ap1): segmented Notes | Folders | Types; one control row: list/card toggle, sort, Filter button (Show notes and files / only notes / only files; filter by Tag, Property, Linked to, Updated; shows "Filter · 1" when active). NO chip row. Inbox is just a folder. Folders = full tree with pinned marker. Types = list with count and home folder.
4. Typed note (np1, np2): under the title one row: type pill (accent) + tag pills (grey) + "+"; below, only the type's fields in a card with icons; empty and agent-written fields folded ("3 empty · 5 from agents"). Tap type pill → Search types, Add a type, Edit <Type> fields, Open all <n> <type>. Two types: fields grouped under each type name.
5. Folder linked to a type (ph2, ph4): page shows that type's table/list, "+" creates a note of that type there; a misplaced note shows "Move to <folder>" (ph3), never auto-moves.

## Shared storage (native and Tauri read and write the same files)

- **Type**: the note's frontmatter `tags:`; a tag with a definition in `tags/<name>.md` (`kore: tag`) is a type, any other is a plain tag. Body `#word` stays a tag.
- **Type definition**: `tags/<name>.md` frontmatter: `icon` (emoji, or `icon:<symbol>` from Kore's tag symbols), `folder` (the home; a trailing `/{title}` gives each note its own folder), `description`, `properties` (`name`, `key`, `type`, `options`, `target`), `extends`.
- **Pinned notes**: `pinned: true` in the note's frontmatter (as today).
- **Pinned folders and types**: `.kore.json` at the vault root, key `pinned`, in order. Every other key of the file is kept on write.

```json
"pinned": [
  { "folder": "daily", "label": "Daily" },
  { "folder": "Active/Projects" },
  { "type": "person" }
]
```

`label` renames the row without renaming the folder; `type` is the folded tag. Tauri has no folder/type pins yet: it should read and write this key.
