import { useEffect, useMemo, useState, type ReactElement } from 'react'
import { createPortal } from 'react-dom'
import { definePlugin } from '@prosekit/core'
import { useEditor, useExtension } from '@meowdown/react'
import { NotePropertiesHeader } from '@/components/notes/note-properties-header'
import { createNoteFieldsPlugin, noteFieldsShown, refreshNoteFields } from './note-fields-plugin'
import { whenEditorMounted } from './when-editor-mounted'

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
  // A non-editable island in the editor: the fields are their own controls,
  // so typing in them neither reaches the Markdown nor moves the caret.
  const [mount] = useState(() => {
    const element = document.createElement('div')
    element.className = 'kore-note-properties-slot'
    element.contentEditable = 'false'
    return element
  })
  useExtension(useMemo(() => definePlugin(createNoteFieldsPlugin({ mount })), [mount]))

  // The fields turning bare, full or empty change where (and whether) they
  // are drawn. Reads no layout: only what the header rendered.
  useEffect(() => {
    let shown = noteFieldsShown(mount)
    const watch = new MutationObserver(() => {
      const next = noteFieldsShown(mount)
      if (next === shown) return
      shown = next
      if (editor.mounted) refreshNoteFields(editor.view)
    })
    watch.observe(mount, {
      childList: true,
      subtree: true,
      attributeFilter: ['data-bare-properties'],
    })
    // The view may have drawn before the header first rendered into the
    // mount: draw once more with what it shows now.
    const cancelMount = whenEditorMounted(editor, () => {
      refreshNoteFields(editor.view)
    })
    return () => {
      cancelMount()
      watch.disconnect()
    }
  }, [editor, mount])

  return createPortal(<NotePropertiesHeader path={path} />, mount)
}
