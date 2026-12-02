# Icons

The app draws from a single icon family: [Solar](https://www.figma.com/community/file/1166831539721848736)'s
`-linear` set — a 24×24 grid and rounded terminals — drawn at a 2px stroke
(`ICON_STROKE_WIDTH`) instead of Solar's 1.5 hairline. At the 14–16px the UI
renders icons at, the hairline comes out under a pixel and reads fainter than
the label beside it; 2 gives the glyph the same presence as the text (Mario,
2026-11-30).

On iPhone the glyphs render larger (24pt in the tab bar), where a stroke that
scales with the glyph came out too heavy (Mario, 2026-12-02). There every icon
draws a non-scaling `--icon-stroke` (1.5pt, `styles/index.css`) at any size,
the way SF Symbols hold one weight.

## Using an icon

```tsx
import { Search } from '@/components/icons'

<Search aria-hidden className="size-4" />
```

Every icon takes the SVG props plus `size` (default `24`, overridden by any
`size-*` class) and `strokeWidth` (default `ICON_STROKE_WIDTH`). `fill`, `stroke`, and
`strokeWidth` all live on the `<svg>` root, so setting one on the element
re-weights the whole glyph. On iPhone a `strokeWidth` acts as a ratio of the
default (`2.5` draws 1.25× the fixed weight), carried as `--icon-stroke-scale`.

## Adding an icon

1. Find the glyph in Solar. Only `-linear` ids are eligible — the `-bold`,
   `-outline`, and `-broken` families are a different hand and will look it.
2. Add `ComponentName: 'solar-id-linear'` to `scripts/icon-manifest.mjs`.
3. Run `pnpm --filter @kore/desktop icons` and commit the regenerated
   `solar-icons.gen.tsx`.

If Solar has no linear equivalent, draw one in `custom-icons.tsx` on the same
grid at the same weight rather than reaching for another library.

The generated file is committed on purpose: the SVG paths get reviewed like any
other source, and the app carries no icon runtime.

## shadcn components

`components.json` still names `lucide` as its icon library — that is the only
value the shadcn CLI emits for. Anything scaffolded with `shadcn add` therefore
arrives importing `lucide-react`; re-point it at `@/components/icons` before
committing, adding the glyph to the manifest if it is not in the set yet.
