# Parity v33: one set of keylines (Kore Native 0.2.10)

Mario, on the Notes home Pinned card: "Perché ci sono errori nella Ui come
questi distanziamenti fatti alla cazzo di cane? Leggi le best practice di
Apple per il design… e applicale".

Sources read: Apple HIG Layout, Lists and tables, Typography. The rules that
apply here: align elements to one leading edge and use indentation only for
hierarchy; group with space or a container, not lines; section headers sit
over the content they name; touch targets at least 44 pt.

## The keylines (Theme.swift, Tokens)

| Token | Value | What it is |
|---|---|---|
| `screenMargin` | 16 | a card's (and any full-width content's) distance from the screen edge |
| `cardInset` | 4 | a card's own padding, the room a pressed row keeps from the edge |
| `cardPadding` | 20 | a card's content from its edge: the system's inset grouped row inset, so Kore cards and SwiftUI lists share one edge |
| `rowPadding` | 16 | a row's padding inside a card (`cardPadding - cardInset`) |
| `iconColumn` | 36 | the column a row's icon sits in, centred |
| `iconGap` | 12 | icon column to text |
| `textLeading` | 68 | text after an icon, from the card edge (84 from the screen) |
| `sectionInset` | 36 | a section label from the screen edge: on the card content edge |
| `rowMinHeight` | 44 | the least a tappable row is tall |

Every screen now lands on three vertical lines: 16 (cards, search pills,
page titles), 36 (section labels, row text without an icon, cardless list
titles), 84 (row text after an icon). Cards lost their hairline border: the
surface tone sets them apart.

Enforced by `KeylineTests` (0.5 pt): the Pinned hint, Add folder or type and
All notes share one edge; Pinned sits on 36; the hint on 84; the Settings
rows share one edge.

## Files

- `*-before-after.png`: 0.2.9 left, 0.2.10 right (Tasks, Settings, Settings
  lower, Chat, Daily, note page), light and dark.
- `*-after.png`: screens with no clean 0.2.9 capture (empty Notes home, All
  notes, Folders, Search, About, Sync, X card), light and dark.

## Self-critique

- Fixed: hint and "Add folder or type" on different edges (20 vs 60); Pinned
  label off the card content; Tasks headers and task text on different edges;
  folder tree text pushed to 92 pt by a leading disclosure column (moved to
  the end, as iOS outlines do); chat suggestions, sidebar and list titles at
  20/24 pt; Sync and About intros off their section labels.
- First pass used a 12 pt card padding; SwiftUI's own Lists (About, Sync,
  Writing, Appearance) keep the system's 20 pt row inset and a list-wide
  override does not reach them, so the intro and the rows split. Adopting 20
  as Kore's card padding put every card and every list on one edge.
- Still open: the note page and Daily keep the editor's own 16 pt text
  column (right for prose, but it is a fourth line next to 36); the masonry
  cards on All notes have their own inner padding; sheets (filters, pin
  picker) were checked for margins only, not redrawn.
- The X card in the after shots shows both states: a vault avatar (Ada) and a
  missing one drawn as initials on an accent disc (Grace).
