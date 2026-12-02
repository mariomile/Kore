import { vaultMediaKind, type VaultMediaKind } from '@kore/core'
import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import type { Plugin } from '@prosekit/pm/state'
import { createBlockWidgetPlugin } from './block-widget-plugin'
import { memoByNode } from './node-memo'
import { claimPlayback, releasePlayback } from './playback'
import { pdfFirstPageUrl } from './preview-image-url'

/**
 * Vault video and audio in the live editor: a paragraph holding nothing but
 * an embedded media file (`![[demo.mp4]]`, `![](assets/memo.m4a)`) draws the
 * file's own player in front of it. The markdown keeps the embed, and the
 * paragraph (meowdown's file pill) hides until the caret is on it, the rule
 * link cards and callout markers follow. The player asks the vault only for
 * the file's first bytes (`preload="metadata"`) until it is played, and one
 * piece of media plays at a time across the note: vault files and link
 * players alike.
 *
 * A PDF draws as a card showing its first page (a cached picture the asset
 * protocol draws natively, fetched only as the card nears the viewport) and
 * opens whole on a click, the way its file pill would.
 */

export interface VaultMediaOptions {
  /** The URL the webview loads a vault file from, or null when it has none. */
  resolveUrl: (href: string) => string | null
  /** Open the embedded file whole (a PDF card's click), by its href. */
  openFile?: (href: string) => void
}

const FILE_MARK = 'mdFile'
const PDF = /\.pdf$/i

/** What a lone file embed draws as: a player, or a PDF's page card. */
type VaultEmbedKind = VaultMediaKind | 'pdf'

interface MediaParagraph {
  readonly href: string
  readonly name: string
  readonly kind: VaultEmbedKind
}

function embedKind(href: string): VaultEmbedKind | null {
  const media = vaultMediaKind(href)
  if (media !== null) {
    return media
  }
  // The same vault-only rule as media: a remote PDF is a link, never fetched.
  const file = (href.split(/[?#]/)[0] ?? href).trim()
  return PDF.test(file) && !/^[a-z][a-z0-9+.-]*:/i.test(file) ? 'pdf' : null
}

/**
 * The media a paragraph plays, or null. Only a paragraph that is one file
 * embed qualifies: a file named inside a sentence stays a pill in it.
 */
export const paragraphMedia = memoByNode(mediaOf)

function mediaOf(paragraph: ProseMirrorNode): MediaParagraph | null {
  if (paragraph.type.name !== 'paragraph') {
    return null
  }
  let href: string | null = null
  let name = ''
  for (let index = 0; index < paragraph.childCount; index += 1) {
    const child = paragraph.child(index)
    if (!child.isText) {
      return null
    }
    if ((child.text ?? '').trim() === '') {
      continue
    }
    const mark = child.marks.find((candidate) => candidate.type.name === FILE_MARK)
    const markHref: unknown = mark?.attrs.href
    if (typeof markHref !== 'string' || (href !== null && href !== markHref)) {
      return null
    }
    const markName: unknown = mark?.attrs.name
    href = markHref
    name = typeof markName === 'string' && markName !== '' ? markName : markHref
  }
  const kind = href === null ? null : embedKind(href)
  return href === null || kind === null ? null : { href, name, kind }
}

/** Hand `media` the app's one playback slot whenever it plays. */
function playAlone(media: HTMLMediaElement): void {
  const pause = (): void => {
    media.pause()
  }
  media.addEventListener('play', () => {
    claimPlayback(pause)
  })
  media.addEventListener('pause', () => {
    releasePlayback(pause)
  })
}

const SVG_NS = 'http://www.w3.org/2000/svg'

/** A 24px stroke glyph, drawn like the app's Solar icons. */
function glyph(className: string, paths: readonly string[]): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, 'svg')
  svg.setAttribute('viewBox', '0 0 24 24')
  svg.setAttribute('aria-hidden', 'true')
  svg.setAttribute('fill', 'none')
  svg.setAttribute('stroke', 'currentColor')
  svg.setAttribute('stroke-width', '2')
  svg.setAttribute('stroke-linecap', 'round')
  svg.setAttribute('stroke-linejoin', 'round')
  svg.setAttribute('class', className)
  for (const d of paths) {
    const path = document.createElementNS(SVG_NS, 'path')
    path.setAttribute('d', d)
    svg.append(path)
  }
  return svg
}

/** Solar `notes-linear`, the glyph a PDF's card has on a folder page. */
const DOCUMENT_GLYPH = [
  'M3 10C3 6.229 3 4.343 4.172 3.172C5.343 2 7.229 2 11 2H13C16.771 2 18.657 2 19.828 3.172C21 4.343 21 6.229 21 10V14C21 17.771 21 19.657 19.828 20.828C18.657 22 16.771 22 13 22H11C7.229 22 5.343 22 4.172 20.828C3 19.657 3 17.771 3 14V10Z',
  'M8 12H16',
  'M8 8H16',
  'M8 16H13',
]
/** Solar `arrow-right-up-linear`: opens whole. */
const OPEN_GLYPH = ['M7 17L17 7', 'M10 7H17V14']

/** The file's name without its folder or `.pdf`: what the card is titled. */
function pdfTitle(name: string): string {
  const base = name.split('/').at(-1) ?? name
  return base.replace(PDF, '') || base
}

/**
 * A PDF's card: its first page as a sheet over the card's tone, the name
 * under it. The page loads lazily and, when it can't be drawn (a locked PDF,
 * a host without Core Graphics), the card folds to its name row alone.
 */
function pdfElement(media: MediaParagraph, url: string, open: (() => void) | null): HTMLElement {
  const card = document.createElement('div')
  card.className = 'kore-vault-media'
  card.dataset.kind = 'pdf'
  card.contentEditable = 'false'
  const title = pdfTitle(media.name)
  if (open !== null) {
    card.setAttribute('role', 'button')
    card.tabIndex = 0
    card.setAttribute('aria-label', `Open ${title}`)
    card.addEventListener('click', (event) => {
      event.preventDefault()
      open()
    })
    card.addEventListener('keydown', (event) => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault()
        open()
      }
    })
  }
  const stage = document.createElement('div')
  stage.className = 'kore-vault-pdf-stage'
  const page = document.createElement('img')
  page.className = 'kore-vault-pdf-page'
  page.alt = ''
  page.draggable = false
  page.loading = 'lazy'
  page.decoding = 'async'
  page.addEventListener('load', () => {
    card.dataset.page = 'ready'
  })
  page.addEventListener('error', () => {
    card.dataset.page = 'none'
    stage.remove()
  })
  page.src = pdfFirstPageUrl(url)
  stage.append(page)

  const footer = document.createElement('div')
  footer.className = 'kore-vault-pdf-footer'
  const badge = document.createElement('span')
  badge.className = 'kore-vault-pdf-badge'
  badge.append(glyph('kore-vault-pdf-glyph', DOCUMENT_GLYPH))
  const label = document.createElement('span')
  label.className = 'kore-vault-pdf-label'
  const name = document.createElement('span')
  name.className = 'kore-vault-pdf-name'
  name.textContent = title
  const kind = document.createElement('span')
  kind.className = 'kore-vault-pdf-kind'
  kind.textContent = 'PDF'
  label.append(name, kind)
  footer.append(badge, label)
  if (open !== null) {
    footer.append(glyph('kore-vault-pdf-open', OPEN_GLYPH))
  }
  card.append(stage, footer)
  return card
}

function mediaElement(kind: VaultMediaKind, label: string, url: string): HTMLElement {
  const box = document.createElement('div')
  box.className = 'kore-vault-media'
  box.dataset.kind = kind
  box.contentEditable = 'false'
  const player = document.createElement(kind)
  player.className = 'kore-vault-media-player'
  player.src = url
  player.controls = true
  player.preload = 'metadata'
  if (player instanceof HTMLVideoElement) {
    player.playsInline = true
  }
  player.setAttribute('aria-label', label)
  playAlone(player)
  if (kind === 'audio') {
    const name = document.createElement('div')
    name.className = 'kore-vault-media-name'
    name.textContent = label
    box.append(name)
  }
  box.append(player)
  return box
}

/** The ProseMirror plugin behind `VaultMedia`. */
export function createVaultMediaPlugin(options: VaultMediaOptions): Plugin {
  return createBlockWidgetPlugin<{ media: MediaParagraph; url: string }>({
    name: 'kore-vault-media',
    match: (paragraph) => {
      const media = paragraphMedia(paragraph)
      const url = media === null ? null : options.resolveUrl(media.href)
      return media === null || url === null ? null : { media, url }
    },
    identity: ({ url }) => url,
    render: ({ media, url }) => {
      if (media.kind !== 'pdf') {
        return mediaElement(media.kind, media.name, url)
      }
      const { openFile } = options
      return pdfElement(
        media,
        url,
        openFile === undefined
          ? null
          : () => {
              openFile(media.href)
            },
      )
    },
    sourceClass: 'kore-vault-media-source',
  })
}
