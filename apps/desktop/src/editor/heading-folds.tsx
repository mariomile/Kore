import { useMemo } from 'react'
import { definePlugin } from '@prosekit/core'
import { useExtension, useKeymap } from '@meowdown/react'
import { readHeadingFolds, writeHeadingFolds } from '@/lib/heading-folds-store'
import { createHeadingFoldPlugin, toggleFoldAtCaret } from './heading-fold-plugin'

interface HeadingFoldsProps {
  /** The vault the note belongs to: folds are remembered per vault. */
  vault: string
  /** Graph-relative path of the note: folds are remembered per note. */
  path: string
}

const headingFoldKeymap = { 'Mod-Alt-Enter': toggleFoldAtCaret }

/**
 * Fold a heading's section from the chevron at the end of its line, or with
 * ⌘⌥↩ on the heading or inside its section. Folds are remembered per note.
 * Mounted as a NoteEditor child.
 */
export function HeadingFolds({ vault, path }: HeadingFoldsProps): null {
  useExtension(
    useMemo(
      () =>
        definePlugin(
          createHeadingFoldPlugin({
            initial: readHeadingFolds(vault, path),
            onChange: (folded) => writeHeadingFolds(vault, path, folded),
          }),
        ),
      [vault, path],
    ),
  )
  useKeymap(headingFoldKeymap)
  return null
}
