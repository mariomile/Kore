import { useEffect } from 'react'
import type { EditorExtension } from '@meowdown/core'
import { useEditor } from '@meowdown/react'
import { youtubeMomentMarkdown } from '@kore/core'
import { TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { isListNode } from './block-selection-plugin'
import { whenEditorMounted } from './when-editor-mounted'
import { startYouTubePreview, YOUTUBE_CLICK_EVENT, youtubeClickDetail } from './youtube-preview'

/**
 * Where a moment of the video drawn at `stage` goes: after the list item that
 * holds the video (a sibling bullet), else after its line. Null when the
 * video is no longer in the note.
 */
function momentPosition(view: EditorView, stage: HTMLElement): number | null {
  const content = stage.closest('.md-image-view')?.querySelector('.md-image-view-content')
  if (!(content instanceof HTMLElement)) {
    return null
  }
  let $pos
  try {
    $pos = view.state.doc.resolve(view.posAtDOM(content, 0))
  } catch {
    return null
  }
  if (!$pos.parent.isTextblock) {
    return null
  }
  for (let depth = $pos.depth - 1; depth > 0; depth -= 1) {
    if (isListNode($pos.node(depth))) {
      return $pos.after(depth)
    }
  }
  return $pos.after()
}

/**
 * YouTube Previews play inside the note (`youtube-preview`): Kore takes
 * Meowdown's poster click, plays the video with its own controls, and "Save
 * moment" writes `- [7:05](https://youtu.be/ID?t=425) ` under the video with
 * the caret after it, ready for a few words. Mounted as a NoteEditor child.
 */
export function YouTubePreviews(): null {
  const editor = useEditor<EditorExtension>()

  useEffect(() => {
    let detach: (() => void) | null = null
    const cancelMount = whenEditorMounted(editor, () => {
      const root = editor.view.dom
      const saveMoment = (stage: HTMLElement, videoId: string, seconds: number) => {
        const view = editor.view
        const paragraph = view.state.schema.nodes.paragraph
        const at = momentPosition(view, stage)
        if (at === null || paragraph === undefined) {
          return
        }
        const tr = view.state.tr.insert(at, paragraph.create())
        tr.setSelection(TextSelection.create(tr.doc, at + 1))
        view.dispatch(tr)
        view.focus()
        editor.commands.insertMarkdown(youtubeMomentMarkdown(videoId, seconds))
      }
      const onPlay = (event: Event) => {
        const detail = youtubeClickDetail(event)
        if (detail !== null && startYouTubePreview(detail, { saveMoment })) {
          event.preventDefault()
        }
      }
      root.addEventListener(YOUTUBE_CLICK_EVENT, onPlay)
      detach = () => root.removeEventListener(YOUTUBE_CLICK_EVENT, onPlay)
    })
    return () => {
      cancelMount()
      detach?.()
    }
  }, [editor])

  return null
}
