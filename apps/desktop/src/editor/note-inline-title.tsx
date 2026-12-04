import { useEffect, useMemo, useState, type ReactElement } from 'react'
import { createPortal } from 'react-dom'
import { definePlugin } from '@prosekit/core'
import { Selection } from '@prosekit/pm/state'
import { useEditor, useExtension } from '@meowdown/react'
import { createInlineTitlePlugin } from './inline-title-plugin'

interface NoteInlineTitleProps {
  /** The note's name as a reader sees it (frontmatter `title:`, else the file name). */
  title: string
}

/**
 * Draws the note's name as its title when the Markdown has no `#` line
 * (`inline-title-plugin` decides when). Mounted as a NoteEditor child. The
 * title is an `<h1>` in the editor's root, so it takes the title's type,
 * spacing and the typed fields slot under it like a written title does. It
 * is not editable: a click puts the caret at the start of the body.
 */
export function NoteInlineTitle({ title }: NoteInlineTitleProps): ReactElement {
  const editor = useEditor()
  const [mount] = useState(() => {
    const element = document.createElement('h1')
    element.className = 'kore-inline-title'
    element.contentEditable = 'false'
    return element
  })
  useExtension(useMemo(() => definePlugin(createInlineTitlePlugin({ mount })), [mount]))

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
