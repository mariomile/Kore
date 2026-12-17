import { useLayoutEffect, useMemo, useRef, useState, type ReactElement } from 'react'
import { createPortal } from 'react-dom'
import { definePlugin } from '@prosekit/core'
import { useEditor, useExtension } from '@meowdown/react'
import { NotePropertiesHeader } from '@/components/notes/note-properties-header'
import { useNotePropertiesShown } from '@/components/notes/note-properties-shown'
import { createNoteFieldsPlugin, showNoteFields } from './note-fields-plugin'

interface EditorNotePropertiesProps {
  /** Graph-relative path of the note whose typed fields are shown. */
  path: string
}

/**
 * A typed note's properties between its title and body, drawn inside the
 * editor's flow by `note-fields-plugin` (the Markdown never holds them), so
 * a note lays out once with its fields in place. Mounted as a NoteEditor
 * child.
 */
export function EditorNoteProperties({ path }: EditorNotePropertiesProps): ReactElement {
  const editor = useEditor()
  const shown = useNotePropertiesShown(path)
  // A non-editable island in the editor: the fields are their own controls,
  // so typing in them neither reaches the Markdown nor moves the caret.
  const [mount] = useState(() => {
    const element = document.createElement('div')
    element.className = 'kore-note-properties-slot'
    element.contentEditable = 'false'
    return element
  })
  // What the fields show, read by the plugin when it starts (that can be
  // after this render) and pushed to it on every change after.
  const latestShown = useRef(shown)
  useExtension(
    useMemo(() => definePlugin(createNoteFieldsPlugin({ mount, shown: latestShown })), [mount]),
  )
  // Before paint, so fields that just loaded land in the same frame.
  useLayoutEffect(() => {
    latestShown.current = shown
    if (editor.mounted) showNoteFields(editor.view, shown)
  }, [editor, shown])

  return createPortal(<NotePropertiesHeader path={path} />, mount)
}
