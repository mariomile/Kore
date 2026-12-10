import type { Mark, Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import { Decoration, DecorationSet } from '@prosekit/pm/view'
import { LINK_PACK_LOOKS, linkLabelPart, linkPackKey, linkPackOf } from './link-pack'
import { memoByNode } from './node-memo'
import {
  drawTextblocks,
  updateTextblocks,
  withoutTouched,
  type TextblockDecorator,
} from './textblock-decorations'

/**
 * Mentions: a titled web link in a line, `[Stripe pricing](https://…)`,
 * draws as a pill with the site's mark and the link's words (the Mention
 * look of `@kore/core`'s `link-look`). The Markdown keeps the link: the pill
 * is a widget in front of it and the link's characters are hidden behind it
 * until the caret touches them, the reveal-on-caret rule date chips and link
 * cards use. A press on the pill opens the link.
 */

export interface LinkMentionOptions {
  /** The pill's leading mark for `url`: the site's logo or favicon. */
  icon: (url: string) => HTMLElement | SVGSVGElement
  /** Open the link a pill stands for. */
  open: (url: string, event: MouseEvent) => void
}

/** Where one Mention sits, as offsets into its textblock. */
interface MentionRange {
  /** The whole link, `[` to `)`. */
  readonly start: number
  readonly end: number
  readonly url: string
  readonly label: string
}

/** `stripe.com` for `https://www.stripe.com/x`. */
function hostOf(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '')
  } catch {
    return url
  }
}

/** A Mention being read, child by child. */
interface OpenMention {
  readonly pack: Mark
  readonly start: number
  end: number
  url: string
  label: string
}

/** The Mentions of one textblock: every titled http(s) link, in order. */
const textblockMentions = memoByNode((block: ProseMirrorNode): readonly MentionRange[] => {
  if (block.type.spec.code === true) {
    return []
  }
  const found: MentionRange[] = []
  let open: OpenMention | null = null
  const close = (): void => {
    const label = open?.label.trim() ?? ''
    // A link that reads as its own address is a plain link, not a Mention.
    if (open !== null && open.url !== '' && label !== open.url) {
      found.push({
        start: open.start,
        end: open.end,
        url: open.url,
        label: label === '' ? hostOf(open.url) : label,
      })
    }
    open = null
  }
  block.forEach((child, offset) => {
    const pack = linkPackOf(child.marks)
    const key = pack === undefined ? null : linkPackKey(pack)
    if (pack === undefined || key === null || LINK_PACK_LOOKS[key] !== 'mention') {
      close()
      return
    }
    if (open === null || !open.pack.eq(pack)) {
      close()
      open = { pack, start: offset, end: offset, url: '', label: '' }
    }
    open.end = offset + child.nodeSize
    const part = linkLabelPart(child)
    if (part !== null) {
      open.url = part.href
      open.label += part.words
    }
  })
  close()
  return found
})

function mentionPillElement(range: MentionRange, icon: Element): HTMLElement {
  const pill = document.createElement('span')
  pill.className = 'kore-mention'
  pill.contentEditable = 'false'
  pill.title = range.url
  pill.dataset.mention = range.url
  const mark = document.createElement('span')
  mark.className = 'kore-mention-mark'
  mark.append(icon)
  const label = document.createElement('span')
  label.className = 'kore-mention-label'
  label.textContent = range.label
  pill.append(mark, label)
  return pill
}

function pillWidget(range: MentionRange, options: LinkMentionOptions) {
  return (): HTMLElement => {
    const pill = mentionPillElement(range, options.icon(range.url))
    // Any button: the caret stays out, so a right-click keeps the pill drawn
    // under its menu instead of opening the link's source.
    pill.addEventListener('mousedown', (event) => {
      event.preventDefault()
    })
    pill.addEventListener('click', (event) => {
      event.preventDefault()
      options.open(range.url, event)
    })
    return pill
  }
}

function blockDecorations(
  block: ProseMirrorNode,
  pos: number,
  options: LinkMentionOptions,
  generation: number,
): Decoration[] {
  const decorations: Decoration[] = []
  for (const range of textblockMentions(block)) {
    const start = pos + 1 + range.start
    const end = pos + 1 + range.end
    decorations.push(
      Decoration.widget(start, pillWidget(range, options), {
        side: -1,
        ignoreSelection: true,
        stopEvent: (event) => event.type !== 'contextmenu',
        key: `mention:${generation}:${range.url}:${range.label}`,
      }),
      Decoration.inline(start, end, { class: 'kore-mention-source' }),
    )
  }
  return decorations
}

let generation = 0

/** The ProseMirror plugin behind `LinkMentions`. */
export function createLinkMentionPlugin(options: LinkMentionOptions): Plugin<DecorationSet> {
  // A new plugin (its marks may now fetch favicons) draws new pills. Its
  // own key keeps a reconfigured editor from carrying the old plugin's
  // pills over as its state, and new widget keys keep ProseMirror from
  // reusing their DOM.
  generation += 1
  const drawn = generation
  const linkMentionKey = new PluginKey<DecorationSet>('kore-link-mentions')
  const decorate: TextblockDecorator = (block, pos) => blockDecorations(block, pos, options, drawn)
  return new Plugin<DecorationSet>({
    key: linkMentionKey,
    state: {
      init: (_config, { doc }) => drawTextblocks(doc, decorate),
      apply: (tr, previous) => updateTextblocks(previous, tr, decorate),
    },
    props: {
      decorations: (state) => {
        const pills = linkMentionKey.getState(state)
        return pills === undefined ? DecorationSet.empty : withoutTouched(pills, state)
      },
    },
  })
}
