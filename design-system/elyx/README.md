# Kore in Elyx

Kore's design system as an [Elyx](https://elyx.design) project: tokens,
components and screens as `.elyx` text files, opened in the Elyx app or driven
with the `elyx` CLI.

## The rule

`design-system/tokens/*.css` stays the one source of every value. The files in
`tokens/` here are generated from it by `design-system/scripts/gen-elyx.mjs`
(through `design-system/scripts/tokens.mjs`, the same reader the Native Swift
tokens use). Never edit `tokens/*.elyx` by hand: change the CSS, then

```sh
pnpm gen:elyx        # write
pnpm lint:elyx       # CI: fails when a generated file is stale
```

Components and screens are hand-written and reference tokens only.

## Contexts

One component serves both platforms and both appearances:

- `appearance`: light is context-free, `dark` derives (`colors.dark.elyx`).
- `platform`: iPhone is context-free, `mac` derives (`type.mac.elyx`,
  `layout.mac.elyx`): type roles, row heights, glyph slot, control heights.

A screen picks its context with `@with-context(platform=mac, appearance=dark)`
on its `file` block or on one top-level frame.

## Layout

```text
tokens/       generated: colors, space, radius, type roles, layout
components/   KoreRow, KoreCard, SectionLabel, KorePill, KoreIconButton,
              KoreSegmented, search pill, note row, task row, heat cell
  iphone/     screen, tab bar, collection/document headers, sheet header
  mac/        window (toolbar, sidebar with tabs, page, rail), sidebar
              row, table row
screens/      each screen: today (a screenshot of the app, in today/) and
              target, light and dark
  iphone/     Daily, All notes, note, Tasks, Settings, chat
  mac/        Daily, All notes, note + rail, Tasks, Insights, Settings
brand/        the Kore mark (light/dark image tokens)
library.elyx  every component, iPhone/Mac x light/dark
icons/        Kore Solar glyphs (copied from Kore Native's asset catalog)
```

## CLI

```sh
npm install --global @elyx-design/cli     # Node 24+
cd design-system/elyx
elyx diagnostics .
elyx render library.elyx --scale 2 -o library.png
elyx render screens/iphone/daily.elyx --context appearance=dark -o daily-dark.png
```
