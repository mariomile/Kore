import { clockLabel, youtubeMomentOf, youtubeVideoRef, type YouTubeMoment } from '@kore/core'
import type { Mark, Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey, type Transaction } from '@prosekit/pm/state'
import { Decoration, DecorationSet } from '@prosekit/pm/view'
import { memoByNode } from './node-memo'
import { element } from './widget-dom'

/**
 * Saved moments as chips under their video. "Save moment" writes
 * `- [7:05](https://youtu.be/ID?t=425) Latency` into the note; every such
 * line anywhere in the note shows again as a chip under that video's
 * Preview (`![](youtube-url)`), after which a "+ Save moment" chip saves
 * another. The chips are a widget at the end of the Preview's line, so the
 * Markdown stays exactly what Obsidian and Kore Native read.
 */

/** What a chip asks for: play from a second, or save the playing one. */
export type MomentChipAction =
  | { readonly kind: 'play'; readonly videoId: string; readonly seconds: number }
  | { readonly kind: 'save'; readonly videoId: string }

export const MOMENT_CHIP_EVENT = 'kore-yt-moment-chip'

/** What one textblock holds of YouTube: Preview videos, or a saved moment. */
interface BlockYouTube {
  /** Every video drawn as a Preview in the block. */
  readonly videos: readonly string[]
  readonly moment: YouTubeMoment | null
}

const NONE: BlockYouTube = { videos: [], moment: null }

const blockYouTube = memoByNode((block: ProseMirrorNode): BlockYouTube => {
  if (block.type.spec.code === true || !block.textContent.includes('youtu')) {
    return NONE
  }
  const videos: string[] = []
  // One image's characters can span several text children: count it once.
  let image: Mark | undefined
  block.forEach((child) => {
    const mark = child.marks.find((candidate) => candidate.type.name === 'mdImage')
    if (mark !== undefined && (image === undefined || !mark.eq(image))) {
      const src: unknown = mark.attrs.src
      const ref = typeof src === 'string' ? youtubeVideoRef(src) : null
      if (ref !== null) {
        videos.push(ref.videoId)
      }
    }
    image = mark
  })
  const moment = youtubeMomentOf(block.textContent)
  return videos.length === 0 && moment === null ? NONE : { videos, moment }
})

function chip(className: string, text: string, action: MomentChipAction): HTMLButtonElement {
  const button = element('button', className, text)
  button.type = 'button'
  button.addEventListener('mousedown', (event) => event.preventDefault())
  button.addEventListener('click', (event) => {
    event.preventDefault()
    button.dispatchEvent(
      new CustomEvent<MomentChipAction>(MOMENT_CHIP_EVENT, { bubbles: true, detail: action }),
    )
  })
  return button
}

/** The chip row under one video: its moments in note order, then Save moment. */
function chipRow(videoId: string, index: number, moments: readonly YouTubeMoment[]): HTMLElement {
  const row = element('span', 'kore-yt-moments')
  row.contentEditable = 'false'
  row.dataset.videoId = videoId
  // Which of the line's videos the row belongs to, counted from 0.
  row.dataset.index = String(index)
  for (const moment of moments) {
    const label = [clockLabel(moment.seconds), moment.words].filter(Boolean).join(' ')
    const button = chip('kore-yt-moment', label, {
      kind: 'play',
      videoId,
      seconds: moment.seconds,
    })
    button.setAttribute('aria-label', `Play from ${clockLabel(moment.seconds)}`)
    row.append(button)
  }
  const save = chip('kore-yt-moment kore-yt-moment-save', '+ Save moment', {
    kind: 'save',
    videoId,
  })
  save.setAttribute('aria-label', 'Save this moment to the note')
  row.append(save)
  return row
}

function draw(doc: ProseMirrorNode): DecorationSet {
  const previews: { videoId: string; index: number; end: number }[] = []
  const moments = new Map<string, YouTubeMoment[]>()
  doc.descendants((node, pos) => {
    if (!node.isTextblock) {
      return true
    }
    const found = blockYouTube(node)
    for (const [index, videoId] of found.videos.entries()) {
      previews.push({ videoId, index, end: pos + node.nodeSize - 1 })
    }
    if (found.moment !== null) {
      const list = moments.get(found.moment.videoId) ?? []
      list.push(found.moment)
      moments.set(found.moment.videoId, list)
    }
    return false
  })
  if (previews.length === 0) {
    return DecorationSet.empty
  }
  return DecorationSet.create(
    doc,
    previews.map(({ videoId, index, end }) => {
      const list = moments.get(videoId) ?? []
      // The same moments reuse the same DOM: typing elsewhere redraws nothing.
      const key = `moments:${videoId}:${index}:${list.map((m) => `${m.seconds} ${m.words}`).join('\n')}`
      return Decoration.widget(end, () => chipRow(videoId, index, list), {
        key,
        side: 1,
        ignoreSelection: true,
        stopEvent: () => true,
      })
    }),
  )
}

/** Whether the textblocks a change touched, before or after it, hold any YouTube. */
function touchesYouTube(tr: Transaction): boolean {
  const start = tr.doc.content.findDiffStart(tr.before.content)
  if (start === null) {
    return false
  }
  const end = tr.doc.content.findDiffEnd(tr.before.content) ?? { a: start, b: start }
  const holds = (doc: ProseMirrorNode, from: number, to: number): boolean => {
    let found = false
    doc.nodesBetween(Math.max(0, from - 1), Math.min(doc.content.size, to + 1), (node) => {
      if (found) {
        return false
      }
      if (node.isTextblock) {
        found = blockYouTube(node) !== NONE
        return false
      }
      return true
    })
    return found
  }
  return (
    holds(tr.doc, start, Math.max(start, end.a)) || holds(tr.before, start, Math.max(start, end.b))
  )
}

export const youtubeMomentsKey = new PluginKey<DecorationSet>('kore-youtube-moments')

export function createYouTubeMomentsPlugin(): Plugin<DecorationSet> {
  return new Plugin<DecorationSet>({
    key: youtubeMomentsKey,
    state: {
      init: (_, state) => draw(state.doc),
      apply: (tr, previous) => {
        if (!tr.docChanged) {
          return previous
        }
        // Most keystrokes touch no video and no moment: carry the chips along.
        return touchesYouTube(tr) ? draw(tr.doc) : previous.map(tr.mapping, tr.doc)
      },
    },
    props: {
      decorations: (state) => youtubeMomentsKey.getState(state),
    },
  })
}
