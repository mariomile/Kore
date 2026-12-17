import { useEffect, useMemo } from 'react'
import type { EditorExtension } from '@meowdown/core'
import { useEditor, useExtension } from '@meowdown/react'
import { definePlugin } from '@prosekit/core'
import { youtubeMomentMarkdown, youtubeMomentOf, youtubeVideoRef } from '@kore/core'
import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { isListNode } from './block-selection-plugin'
import { whenEditorMounted } from './when-editor-mounted'
import {
  createYouTubeMomentsPlugin,
  MOMENT_CHIP_EVENT,
  type MomentChipAction,
} from './youtube-moments-plugin'
import {
  playingSeconds,
  seekPlayingVideo,
  startYouTubePreview,
  YOUTUBE_CLICK_EVENT,
  youtubeClickDetail,
} from './youtube-preview'

/** The textblock at the DOM node `at` (inside a video's line), or null. */
function lineAt(view: EditorView, at: Element) {
  const content = at.closest('.md-image-view')?.querySelector('.md-image-view-content') ?? at
  try {
    const $pos = view.state.doc.resolve(view.posAtDOM(content, 0))
    return $pos.parent.isTextblock ? $pos : null
  } catch {
    return null
  }
}

/** Whether `node` is a moment line of `videoId` (a bullet or a plain line). */
function isMomentOf(node: ProseMirrorNode, videoId: string): boolean {
  const line = isListNode(node) ? node.firstChild : node
  return line?.isTextblock === true && youtubeMomentOf(line.textContent)?.videoId === videoId
}

/**
 * Where a new moment of `videoId`, whose video is drawn at `at`, goes: after
 * the line that holds the video (or the bullet around it) and the moments
 * already saved under it, so they read in the order they were saved. Null
 * when the video is no longer in the note.
 */
function momentPosition(view: EditorView, at: Element, videoId: string): number | null {
  const $pos = lineAt(view, at)
  if ($pos === null) {
    return null
  }
  let depth = $pos.depth
  for (let level = $pos.depth - 1; level > 0; level -= 1) {
    if (isListNode($pos.node(level))) {
      depth = level
      break
    }
  }
  let end = $pos.after(depth)
  const { doc } = view.state
  for (let next = doc.resolve(end).nodeAfter; next !== null; next = doc.resolve(end).nodeAfter) {
    if (!isMomentOf(next, videoId)) {
      break
    }
    end += next.nodeSize
  }
  return end
}

/** The poster a chip row's video plays from, when it is not playing. */
function posterFor(row: Element): Element | null {
  const line = row.parentElement
  const index = Number((row as HTMLElement).dataset.index ?? '0')
  return line?.querySelectorAll('[data-poster]')[index] ?? null
}

/**
 * Play the video of the note that a moment link (`youtu.be/ID?t=425`),
 * pressed at `pressed`, points at, from that second. Returns false (open the link) when the note
 * does not show that video.
 */
export function playMomentInNote(pressed: EventTarget | null, href: string): boolean {
  const root = pressed instanceof Element ? pressed.closest('.ProseMirror') : null
  const target = youtubeVideoRef(href)
  if (root === null || target === null) {
    return false
  }
  if (seekPlayingVideo(href)) {
    return true
  }
  const row = root.querySelector(`.kore-yt-moments[data-video-id="${CSS.escape(target.videoId)}"]`)
  if (row === null || posterFor(row) === null) {
    return false
  }
  const action: MomentChipAction = {
    kind: 'play',
    videoId: target.videoId,
    seconds: target.startSeconds ?? 0,
  }
  row.dispatchEvent(new CustomEvent(MOMENT_CHIP_EVENT, { bubbles: true, detail: action }))
  return true
}

/** Read a chip event's action, or null when it is not one. */
function chipAction(event: Event): MomentChipAction | null {
  if (!(event instanceof CustomEvent)) {
    return null
  }
  const detail: unknown = event.detail
  return typeof detail === 'object' && detail !== null && 'kind' in detail
    ? (detail as MomentChipAction)
    : null
}

/**
 * YouTube Previews play inside the note (`youtube-preview`): Kore takes
 * Meowdown's poster click, plays the video with its own controls, and "Save
 * moment" writes `- [7:05](https://youtu.be/ID?t=425) ` under the video with
 * the caret after it, ready for a few words. Every saved moment shows again
 * as a chip under its video (`youtube-moments-plugin`): a chip plays from
 * there, "+ Save moment" saves the playing second (or starts the video).
 * Mounted as a NoteEditor child.
 */
export function YouTubePreviews(): null {
  const editor = useEditor<EditorExtension>()
  useExtension(useMemo(() => definePlugin(createYouTubeMomentsPlugin()), []))

  useEffect(() => {
    let detach: (() => void) | null = null
    const cancelMount = whenEditorMounted(editor, () => {
      const root = editor.view.dom
      const saveMoment = (at: Element, videoId: string, seconds: number) => {
        const view = editor.view
        const paragraph = view.state.schema.nodes.paragraph
        const position = momentPosition(view, at, videoId)
        if (position === null || paragraph === undefined) {
          return
        }
        const tr = view.state.tr.insert(position, paragraph.create())
        tr.setSelection(TextSelection.create(tr.doc, position + 1))
        view.dispatch(tr)
        view.focus()
        editor.commands.insertMarkdown(youtubeMomentMarkdown(videoId, seconds))
      }
      const host = { saveMoment }
      const onPlay = (event: Event) => {
        const detail = youtubeClickDetail(event)
        if (detail !== null && startYouTubePreview(detail, host)) {
          event.preventDefault()
        }
      }
      const play = (row: Element, videoId: string, seconds: number) => {
        if (seekPlayingVideo(`https://youtu.be/${videoId}?t=${seconds}`)) {
          return
        }
        const poster = posterFor(row)
        if (poster !== null) {
          startYouTubePreview({ videoId, startSeconds: seconds, element: poster }, host)
        }
      }
      const onChip = (event: Event) => {
        const action = chipAction(event)
        const row =
          event.target instanceof Element ? event.target.closest('.kore-yt-moments') : null
        if (action === null || row === null) {
          return
        }
        if (action.kind === 'play') {
          play(row, action.videoId, action.seconds)
          return
        }
        const seconds = playingSeconds(action.videoId)
        // Saving needs a second to save: a video not playing starts first.
        if (seconds === null) {
          play(row, action.videoId, 0)
        } else {
          saveMoment(row, action.videoId, seconds)
        }
      }
      root.addEventListener(YOUTUBE_CLICK_EVENT, onPlay)
      root.addEventListener(MOMENT_CHIP_EVENT, onChip)
      detach = () => {
        root.removeEventListener(YOUTUBE_CLICK_EVENT, onPlay)
        root.removeEventListener(MOMENT_CHIP_EVENT, onChip)
      }
    })
    return () => {
      cancelMount()
      detach?.()
    }
  }, [editor])

  return null
}
