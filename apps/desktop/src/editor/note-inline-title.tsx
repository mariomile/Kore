import { useEffect, useMemo, useRef, useState, type ReactElement } from 'react'
import { createPortal } from 'react-dom'
import { definePlugin } from '@prosekit/core'
import { Selection } from '@prosekit/pm/state'
import { useEditor, useExtension } from '@meowdown/react'
import { getVaultLayout } from '@kore/core'
import { createInlineTitlePlugin, refreshInlineTitle } from './inline-title-plugin'
import { whenEditorMounted } from './when-editor-mounted'

interface NoteInlineTitleProps {
  /** The note's name as a reader sees it (frontmatter `title:`, else the file name). */
  title: string
  /**
   * The note's indexed name, once its row has loaded (`null` before). In a
   * vault that names files after titles, a title line that says something
   * else is a heading, so the name is drawn above it too.
   */
  indexedName: string | null
}

/**
 * Draws the note's name as its title when the Markdown has no `#` line, or
 * one that says something else in an Obsidian vault (`inline-title-plugin`
 * decides when). Mounted as a NoteEditor child. The
 * title is an `<h1>` in the editor's root, so it takes the title's type,
 * spacing and the typed fields slot under it like a written title does. It
 * is not editable: a click puts the caret at the start of the body.
 */
export function NoteInlineTitle({ title, indexedName }: NoteInlineTitleProps): ReactElement {
  const editor = useEditor()
  const [mount] = useState(() => {
    const element = document.createElement('h1')
    element.className = 'kore-inline-title'
    element.contentEditable = 'false'
    return element
  })
  // Read by the plugin when it starts, which can be after the effect below.
  const name = useRef<string | null>(null)
  useExtension(useMemo(() => definePlugin(createInlineTitlePlugin({ mount, name })), [mount, name]))

  useEffect(() => {
    name.current = getVaultLayout().noteFileNames === 'title' ? indexedName : null
    return whenEditorMounted(editor, () => refreshInlineTitle(editor.view))
  }, [editor, indexedName, name])

  useEffect(() => {
    function placeCaret(event: MouseEvent): void {
      event.preventDefault()
      const { view } = editor
      view.dispatch(view.state.tr.setSelection(Selection.atStart(view.state.doc)))
      view.focus()
    }
    mount.addEventListener('mousedown', placeCaret)
    return () => {
      mount.removeEventListener('mousedown', placeCaret)
    }
  }, [editor, mount])

  return createPortal(title, mount)
}
