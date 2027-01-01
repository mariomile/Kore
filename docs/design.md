# Kore design reference

The rules the interface is built to. Tokens live in
[`design-system/tokens/`](../design-system/tokens/), primitives in
[`apps/desktop/src/components/ui/`](../apps/desktop/src/components/ui/),
icons in [`apps/desktop/src/components/icons/`](../apps/desktop/src/components/icons/readme.md).
This document says how they combine; when it and the code disagree, fix one
of them in the same PR.

Grounded in [WCAG 2.2](https://www.w3.org/WAI/WCAG22/quickref/) (2.4.7 Focus
Visible, 2.4.11 Focus Not Obscured, 2.4.13 Focus Appearance, 1.4.3 / 1.4.11
contrast), Apple's
[HIG — Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection),
and the [`:focus-visible`](https://developer.mozilla.org/en-US/docs/Web/CSS/:focus-visible)
contract browsers implement.

## Principles

- **The note is the hero.** Chrome is small (12–14px), quiet, and grey. The
  user's prose is the only thing that gets the full `--text` at 16px+.
- **One accent.** `--accent` (user-selectable; grey, the text's own ink, by
  default in the Native apps, indigo in Tauri) marks the
  primary action, the selected state, links, and keyboard focus. Nothing else
  is saturated. If a surface has two accent-colored things, one is wrong.
- **Hairlines, not boxes.** Separation is a 1px `--border` (7% ink) or a step
  in surface tone (`--surface-sunken`), never a shadow on a resting element.
  Shadows are for things that float.
- **State is tone, not color.** Hover, active, and selected are all steps in
  the ink ramp (`--surface-hover` → `--surface-active`). Color is reserved for the accent rule above
  and for the status inks (`--danger`, `--warning`, `--success`).
- **Every pair passes.** Each text token on each surface of its theme meets
  its floor (4.5:1 for `--text` and `--text-secondary`, 3:1 for
  `--text-muted`). `apps/desktop/src/styles/theme-tokens.test.ts` checks it
  for every solid-color theme, so a new theme cannot ship a miss.
- **Keyboard-native.** Every control reaches keyboard focus and shows it.
  Every text field reaches it and does *not* draw a ring (see States).
- **Do less.** No surface competes with the editor. A new panel, badge,
  glow, or animation needs a reason the existing tokens cannot cover.

## Tokens

Use the semantic aliases; reach for a ramp step (`--indigo-500`,
`--coolgray-300`) only when building a new alias.

| Need | Token | Tailwind |
| --- | --- | --- |
| Page / rails | `--surface-app`, `--surface-sunken` | `bg-surface-app`, `bg-surface-sunken` |
| Cards, editor canvas | `--surface` | `bg-surface` |
| Hover wash / selected row | `--surface-hover`, `--surface-active` | `bg-surface-hover`, `bg-surface-active` |
| Copy | `--text`, `--text-secondary`, `--text-muted` | `text-text`, `text-text-secondary`, `text-text-muted` |
| Dividers / input outline | `--border`, `--border-strong` | `border-border`, `border-border-strong` (shadcn: `border-input`) |
| Drop target highlight | `--border-focus` | `border-border-focus` |
| Keyboard focus on controls | `--focus-ring` | global rule, see States |
| Accent as ink (links, rings, checks) | `--accent`, `--accent-hover`, `--accent-soft`, `--accent-soft-text` | `text-accent`, `bg-accent-soft`, `text-accent-soft-text` |
| Accent as a quiet line (a link's underline, today's ring) when the accent is grey | `--accent-mark` | Native only: `Tokens.accentMark`, `MacTokens.accentMark` |
| Accent as fill (a solid block with a label) | `--accent-fill`, `--accent-fill-hover`, label `--text-on-brand` | `bg-primary` / `bg-accent-fill`, `text-primary-foreground` |
| Status | `--danger`, `--warning`, `--success`, `--info`, each with `-soft` | `text-danger`, `bg-warning-soft`, `bg-success` (dots) |
| Danger (shadcn name) | `--destructive` = `--danger` | `text-destructive`, `bg-destructive/10` |
| Thematic break in a note | `--rule` | — |
| Corners | `--radius` (house, 8px); `--radius-sm/md/lg/xl/2xl` derive from it | `rounded-sm/md/lg/xl/2xl/full` |
| Elevation | `--shadow-input`, `--shadow-sm`, `--shadow-md`, `--shadow-pop` | `shadow-input`, `shadow-sm`, `shadow-md`, `shadow-pop` |
| Motion | `--duration-fast/base/slow`, `--ease-swift` | `duration-100/150/300`, `ease-swift` |

The shadcn vocabulary (`bg-background`, `text-muted-foreground`,
`border-input`, `bg-popover`) is bridged onto the same tokens in
`apps/desktop/src/styles/index.css`; either name is fine inside `ui/`, the
DS names are preferred everywhere else. Two names are deliberately *not*
bridged: `--accent` is the brand color, not shadcn's hover wash (use
`bg-surface-hover` for that), and the shadow ramp is owned by
`design-system/tokens/colors.css` because it changes per theme.

Themes (`data-theme`), accents (`data-accent`), radius (`data-radius`) and
density (`data-density`) are scopes on the document root. A component only
ever names a token, so a theme change moves every surface at once. Never
hard-code a hex in a component, and never use a raw palette class
(`text-red-600`, `bg-amber-500`) for a state: that is what the status
tokens are for, and they follow Paper, Ink and the dark themes.

Radius is one ramp: `data-radius` and Liquid Glass set only `--radius`, and
sm = r − 4, md = r − 2, lg = r, xl = r + 4, 2xl = r + 8 follow from it in
`design-system/tokens/spacing.css`; the `rounded-*` utilities read the same
tokens. Bare `rounded` is a fixed 4px that ignores the setting, so it is not
used: a chip is `rounded-sm`, a control `rounded-md` or `rounded-lg`.

## Typography

One typeface, Inter Variable (`--font-sans`), with `system-ui` on iOS.

| Role | Token | Size |
| --- | --- | --- |
| Section headers, shortcut hints, meta | `--text-2xs` | 12px |
| Sidebar rows, captions, labels | `--text-xs` | 13px |
| Buttons, menu items, default chrome | `--text-sm` | 14px |
| Editor body | `--text-base` | 16px (Kore for Mac: 18 at Medium, 16 and 20 at Small and Large) |
| Note H2 / lead UI heading | `--text-xl` | 20px |
| Note title, daily-note date | `--text-subject` | 28px |

Weights: 400 body, 500 for buttons, nav and titles (the workhorse), 600 for
the note subject and dialog titles. Chrome uses `--leading-normal` (1.5),
prose `--leading-relaxed` (1.7). Inter's default tracking is `-0.011em`; go
tighter (`--tracking-tight`) only at 20px and above. Keep shortcut glyphs
(⌘ ⌥ ⇧) in `--font-shortcut`.

## Spacing and layout

A 4px grid (`--space-1` … `--space-24`). Chrome is dense: 16px sidebar
gutter, 6–10px vertical inside menu items, 32px (`h-8`) control height,
28px (`h-7`) for the small variant. The editor column is
`--editor-measure` (46rem). Row height and nav padding follow the density
setting through `--row-height` and `--nav-padding-y`; do not size a list row
in a component.

Radii are gentle and proportional: `rounded-md` for menu items and small
controls, `rounded-lg` (the house 8px) for buttons, inputs and cards,
`rounded-xl` for dialogs and popovers, `rounded-full` for pills, avatars and
the send button. Components name the scale, never a pixel value, so the
radius setting rescales everything together.

## Color

- Light: near-white canvas, `#17181c` ink. Dark: charcoal, `#ededf0` ink,
  a lifted accent (`#7b7ef4`) so it holds contrast on dark. Each theme
  variant re-declares only what it changes.
- `pnpm lint:colors` checks every promise below for every theme and preset
  accent, and fails a raw color written outside `design-system/tokens/`.
- Body copy and control labels meet 4.5:1 (`--text`, `--text-secondary`).
  `--text-muted` is for placeholders, shortcut hints and meta only — never
  for something the user must read to act.
- Non-text UI (borders of inputs, icons that carry meaning, the focus ring)
  meets 3:1 against its surroundings (WCAG 1.4.11). `--border` (7% ink) is
  decorative and exempt; `--border-strong` is the input outline.
- Status colors mean one thing each: `--danger` (`--destructive`) for
  irreversible actions and errors, `--success` for success, `--warning` for
  warning, `--info` (the accent) for information. Each ink holds 4.5:1 on
  `--surface`, `--surface-app` and its own `-soft` wash. Do not color-code
  categories with them.
- Note, info, todo, success, warning and the failure family of callouts read
  the status tokens. The remaining callout hues (`--cyan-500`, `--amber-500`,
  `--purple-500`) exist only to paint Obsidian callouts in their familiar
  colors (`apps/desktop/src/styles/callouts.css`); no other surface uses them.
- Icons inherit `currentColor`. Use `text-text-muted` for a resting icon,
  `text-text` on hover, `text-accent` only for an "on" state.

## States

Every interactive element has the same five states, and they are produced by
the same tokens everywhere.

| State | Treatment |
| --- | --- |
| Hover | `bg-surface-hover` wash on rows and ghost buttons; `--accent-fill-hover` on solid accent buttons (deeper under a white label, lighter under a dark one, so the label keeps 4.5:1); `text-text` on muted icon buttons. Nothing moves. |
| Active (pressed) | `active:scale-[0.97]` on buttons (150ms, `ease-swift`); `bg-surface-active` on rows. |
| Selected / current | `bg-surface-active` row, `text-text`; accent (`bg-accent`, `bg-accent-soft`) only when selection is *the* primary state of the surface (checked box, current tab pill, chosen option). |
| Disabled | `opacity-50` and `pointer-events-none` / `cursor-not-allowed`. No greyed color swaps. |
| Focus | See below. |

### Focus

Two rules, defined once in `apps/desktop/src/styles/index.css` and never
re-added per component. They are unlayered CSS, so a Tailwind
`focus-visible:` utility cannot override them; that is the point.

**Controls** — buttons, links, checkboxes, switches, select triggers, tabs,
focusable rows and cards:

```css
:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}
```

Shown on keyboard focus only (`:focus-visible`), never on mouse or touch.
A 2px solid outline is the shape WCAG 2.2 SC 2.4.13 names as sufficient:
it covers the 2px perimeter of the control, and `--focus-ring` is the accent,
which the default indigo keeps above 3:1 against both the light and dark
surfaces (pale user accents such as amber or lime trade some of that away;
that is the user's choice, not a component's). The offset keeps the ring off
the control's own border so both stay legible. Outlines follow
`border-radius`, so pills get a round ring for free.

**Text entry** — `<input>`, `<textarea>`, the chat composer, the palette and
find inputs, the note editor:

```css
:focus-visible {
  outline: none; /* the ui/ primitives step the border instead */
}
```

No outline, no ring, no glow, on any input event. Browsers match
`:focus-visible` on a text field the moment it is focused by any means, so
a ring on inputs is a highlight that lights every time you click to type —
the noise this rule exists to remove. The focus indicator is the caret
alone: a field keeps its resting border when focused, and composite fields
(`InputGroup`, the chat composer) never step their wrapper's border with
`focus-within` (Mario, 2026-11-17: "non ci devono essere questi focus sui
composer o altri elementi"). Borderless fields inside a frame (the ⌘K
palette, the find pill, quick capture) behave the same way.

This departs from macOS, which rings text fields in the accent. Kore is an
editor: the caret is always the focus, and the editor itself never draws a
ring. Text fields follow the editor, not the toolbar.

**Not ringed** — menu items, listbox options and command-palette rows show
focus as the row highlight (`focus:bg-surface-hover`), the HIG idiom for
lists; dialogs, menus and listboxes that take focus on open are their own
indicator. Hidden radios behind option cards (Appearance) move the outline
onto the card with `has-[:focus-visible]:outline-2`, the one sanctioned
per-component focus utility, and it must reproduce the control shape above.

Focus must not be obscured (2.4.11): nothing sticky may cover a focused
element, and a focused row inside a scroll container scrolls into view.

## Overlays

Menus, selects, popovers, dialogs, tooltips and toasts share one recipe from
`ui/`: `bg-popover` (88% `--surface` + backdrop blur/saturate, so the layer
reads as *above* the page), `ring-1 ring-foreground/10` as the edge,
`rounded-lg` (menus) or `rounded-xl` (dialogs, palette), and the shadow tier
that matches the height — `shadow-md` for menus and popovers, `shadow-pop`
for dialogs, the palette and toasts. Liquid Glass raises the same
variables; do not add a second glass recipe.

Always use the shadcn component in `ui/` (`DropdownMenu`, `Popover`,
`Dialog`, `Tooltip`, `Command`, `Select`, `Drawer` on mobile). Never
hand-roll an overlay: focus trapping, escape, outside-click and the
animation contract come with the primitive.

Enter with `fade-in-0 zoom-in-95` from the anchor
(`origin-(--transform-origin)`), 150ms `ease-swift`; exit with the reverse.
Menus align to their trigger; dialogs center; the palette sits at the top
third.

## Motion

Short and calm. `--duration-fast` (100ms) for color and opacity,
`--duration-base` (150ms) for presses, lifts and overlay entry,
`--duration-slow` (300ms) only for layout moves such as rail collapse. One
curve, `--ease-swift` (fast out, soft landing). No bounces, no springs, no
motion on hover except the color change itself.

The native iPhone and Mac apps use three springs and a fade instead
(`--spring-snappy/smooth/bouncy-*`, `--fade-duration`; `koreSnappy`,
`koreSmooth`, `koreBouncy`, `koreFade` in Swift). Bouncy is only for a small
reward such as a check. Transform and opacity only, always interruptible, the
new content on screen at the tap. Reduce Motion turns every spring into the fade.
A side column (the Mac's sidebar and context rail) opens and closes on
`--spring-glide-*` (`koreGlide`): the column and the page beside it move as
one piece, its whole width out of the window's edge, with no fade, scale,
stagger or overshoot, and no control changes size or place on the way.
Closed, the Mac's sidebar comes out over the page on the same spring while the
pointer rests on the window's edge: a card with the overlay shadow, and the page
under it holds still.

`prefers-reduced-motion` collapses every transition and animation app-wide
(`index.css`); do not gate individual animations by hand, and do not use
`motion-reduce:` utilities to reintroduce motion.

## Haptics

A haptic confirms something the finger did; it is never decoration. Every
call goes through `haptic(kind)` in `apps/desktop/src/lib/haptics.ts`, which
picks the hardware per platform, so a call site names what happened, not
how it should feel:

| Kind | When | iPhone | Mac trackpad |
| --- | --- | --- | --- |
| `selection` | a value changed: picker, segment, tab, date | selection tick | none |
| `toggle` | a state flipped: checkbox, switch, task done | light | none |
| `action` | a button committed: send, add, apply, clear | light | none |
| `lift` | a press took hold: long-press select, drag pick-up | medium | none |
| `snap` | a drag reached a new place, a pull crossed its threshold | selection tick | alignment |
| `drop` | a drag landed | light | alignment |
| `success` / `warning` / `error` | saved or moved / a delete / a failure | notification | error only |

Plain navigation (opening a note, a sheet, a menu, a screen) stays silent.
Selecting blocks: the first block taken (long-press or a swipe past its
commit point) is a `lift`, each block added after it a `toggle`, each one a
finger sliding along the circles adds or drops a `snap`, and a swipe
coming back under its commit point a `selection` tick.
The Mac never knocks on a click: a Force Touch click already is a haptic,
so a second one reads as a double click. A new `DndContext` gets
`<DragHaptics />` inside it; the settings switch silences everything.

## Do / Don't

**Do**

- Build on `ui/` primitives and the semantic tokens; add a token before
  adding a hex.
- Let the global focus rule work: a new button, link or row needs *no*
  focus classes.
- Use `focus-within:border-border-focus` on a composite text field's frame,
  and nothing else for its focus.
- Keep icons on the Solar linear set at `size-3.5`/`size-4` with the shared
  stroke (`ICON_STROKE_WIDTH`, 2 on the 24px grid); navigation icons
  (sidebar rows, collapsed rails) are `size-4`.
  On iPhone icons draw one non-scaling 1.5pt stroke at every size
  (`--icon-stroke`); emphasise with `strokeWidth` (or `--icon-stroke-scale`
  on a parent), never a CSS `stroke-width`.
- Match control heights (`h-8`, `h-7`) and the 4px grid.

**Don't**

- Don't add `focus-visible:ring-*`, `focus-visible:border-ring`,
  `focus-within:ring-*` or `outline-none` to a component — the first three
  build a second, off-rule indicator; the last is a no-op against the
  unlayered rule and reads as an opt-out that never happens.
- Don't ring, glow or recolor a text field on focus, and don't lift its
  shadow.
- Don't use the accent for hover, dividers or "important" copy.
- Don't invent an overlay, a badge color, a shadow or an easing.
- Don't set a card, a row or a callout apart with a stripe down one edge (a
  colored `border-left`, an inset bar). A block is its surface tone and its
  radius: a callout is a tinted block rounded on every side. In the
  Native apps a plain quote is its indent and its secondary ink, with no rule
  beside it.
- Don't draw lines between rows. The one exception is a Markdown table in a
  note, in the Native apps: a one-point `--border` grid with the page's `md`
  corners and its header on `--surface-hover`, so an empty row or column shows
  (`EditorCore/TableGrid.swift`).
- Don't use Tailwind's default `shadow-lg`/`shadow-xl`; the DS tiers are the
  only elevations.
