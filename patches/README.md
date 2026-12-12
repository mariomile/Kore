# Dependency patches

## Base UI

`@base-ui/react@1.8.0`: backports [mui/base-ui#5645](https://github.com/mui/base-ui/pull/5645)
(merged 2026-09-09, not yet in a release as of 1.8.0). The same two hunks
applied unchanged when moving from 1.7.0, which Meowdown 0.73's `^1.8.0`
requirement forced: one patched copy now serves Kore and Meowdown. Without it a root menu
that has no `Menu.Trigger` (the block-handle menu opens on a virtual anchor)
never registers its floating node id, so its first submenu looks like a
sibling and closes the root with reason `sibling-open`. Drop the patch and its
`patchedDependencies` entry once Kore is on a Base UI release that contains
that PR and `note-editor.test.tsx` ("keeps the block menu open while the Turn
into submenu is hovered") still passes.

## React DOM

`react-dom@19.3.0`: before every commit React records the focused element's
selection so it can restore it if the commit moved focus. For a
contenteditable it computes that selection as character offsets by walking
every DOM node inside it. In Kore the focused contenteditable is a
ProseMirror editor, so any React update anywhere in the app (a tooltip, the
outline's current section while scrolling, a sync badge) walked the whole
open note: on the seed's 280k-character note about 10 ms per commit at 4x CPU,
dozens of times per second of scrolling with the caret in the note. The patch
records offsets only for inputs and textareas (`"selectionStart" in root`);
for a contenteditable the range stays null, so React still restores focus but
leaves the caret to ProseMirror, which keeps its own selection. Kore renders
no React-managed contenteditable. Drop the patch once React stops walking
contenteditables in `commitBeforeMutationEffects`.

## ProseKit

`@prosekit/core@0.13.3` and `@prosekit/web@0.9.3`: batch the extensions that
React hooks add in the same task. `useExtension` queues each extension on its
own `setTimeout`, and every `editor.use` that changes the plugin set
reconfigures the view; when node or mark views change, ProseMirror redraws
the whole document. A note editor mounts a few dozen Kore and Meowdown
extensions, so opening a long note redrew it a few dozen times (measured on a
284k-character note: 3.6 s of blocked main thread to open, 2.4 s with the
patch).

- `@prosekit/core`: `EditorInstance.batch(fn)` (and `Editor.batch`) runs `fn`
  and applies the plugin changes it made with one reconfigure at the end.
- `@prosekit/web`: `queueExtension` collects the adds queued in one task and
  runs them inside one `editor.batch`. Removal is unchanged.

Drop both once ProseKit batches queued extensions itself.

`@prosekit/web@0.9.3` also carries a second, unrelated change in
`dist/block-handle.js`: an editor under an `inert` ancestor has no block
under the pointer, and its block handle closes at once. Kore keeps up to five
notes of a pane drawn but hidden (`inert`, `content-visibility: hidden`), and
ProseKit finds the hovered block from coordinates alone, so a note hidden
with the pointer over it kept its handle open: the handle's positioning then
read the hidden note's rects once a second, and every read laid the hidden
note out again (30-50 ms on a long note, measured in WebKit). No plugin can
do this from outside: the hover state lives inside the handle, and the only
way to reach it is a pointer event, which makes ProseKit measure the editor
it is about to forget.

- `handlePointerEvent` returns before measuring when `view.dom` sits under
  `[inert]`, and reports "no block" with a third argument, `atOnce`.
- `useHoverExtension` clears the hover on `atOnce` without its 180 ms grace
  delay, so nothing measures the hidden note while that timer runs.

`pointer-hover.test.tsx` ("lets go of its block handle and is not measured
again") guards it. Drop these hunks once ProseKit ignores inert editors
itself.

## Meowdown

Kore patches the exact installed `@meowdown/core@0.74.1` and
`@meowdown/react@0.73.1` packages:

- `@meowdown/core`: Adds the `insertMarkdown` `after-block` selection option,
  and makes pointer placement immediate while retaining keyboard caret gliding.
- `@meowdown/markdown@0.72.0`: `isTagChar` accepts `/`, so a nested tag
  (`#domain/product/framework`) parses as one `Hashtag` the way the indexer's
  `TAG_RE` and Obsidian read it, instead of stopping at `#domain`. One-line
  Kore-only hunk; `grammar.test.ts` ("reads a nested tag as one tag") guards it.
- `@meowdown/react`: Adds the host `renderCodeBlock` callback, atomic `updateCode`,
  and the custom code-block presentation styles.

- Both image renderers request lazy loading and asynchronous decoding before
  assigning the source. They reserve the aspect ratio from a resize comment
  or a bounded in-memory cache of natural sizes. A plugin runs too late to
  defer a request once the mark view has assigned the image source. Keep
  the two hunks together until upstream handles this in both views.
- Both: X post embeds render from a saved snapshot when the image comment
  holds one whose id matches the link, and the editor persists the first
  resolved X post into that comment (Meowdown did both only for YouTube).
  Kore-only hunks, in `ImageMarkView#buildPostEmbed` (core) and `PostEmbed`
  (react); keep them when regenerating until upstream does the same.

The code-block changes come from [Meowdown PR #612](https://github.com/prosekit/meowdown/pull/612)
(the rebase of #546), head `671687c`, whose base is `7fd9427`, the commit that
published core 0.74.1 and react 0.73.1. The patch payloads are the built
`dist/` files of that head, diffed against the published packages.
Upstream's `CodeBlockView` prop (#548) is not a replacement: it swaps the whole
code-block view, and the default one is not exported.

The caret hunks backport [Meowdown PR #654](https://github.com/prosekit/meowdown/pull/654)
(source commit `36deb24`). They add pointer/keyboard tracking to `VirtualCaretView`
and reuse its existing no-transition placement path for pointer selections.
Keep these hunks when regenerating the core patch until Kore consumes that fix
from a released package. `note-editor.test.tsx` verifies immediate block clicks
and the return to keyboard gliding against the installed patched package.

To regenerate:

1. In a Meowdown clone, `pnpm install` and build `@meowdown/core` and
   `@meowdown/react` at the base commit, then at the PR head.
2. CSS-module class names (`meow_<Name>_<hash>`) carry a hash of the build
   path, so a local build differs from npm only in those hashes. Pair the
   hashes of the local base build's `react/dist/style.css` with the npm
   tarball's `style.css`, in document order: each local hash maps to exactly
   one published hash. Applying the map to the local base build's
   `index.js` and `style.css` must reproduce the tarball byte for byte;
   then apply it to the PR head's files.
3. `pnpm patch @meowdown/<pkg>@<version> --edit-dir <dir>`, copy the mapped
   PR head `dist/index.js`, `dist/index.d.ts` and (react) `dist/style.css`
   over it, and `pnpm patch-commit <dir>`.

The react patch also renames `Fragment$1` to `Fragment$2` at a few call
sites: the bundler's import numbering shifted in the PR build. It is not a
behavior change.

Delete both patch files and their `patchedDependencies` entries only after Kore
uses a released Meowdown version containing PRs #612 and #654 and passes a frozen install,
the focused editor tests, `pnpm check`, and `pnpm build` without the patches.
