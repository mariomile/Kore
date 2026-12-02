import { pdfFirstPageUrl } from './preview-image-url'
import { element, strokeGlyph } from './widget-dom'

/**
 * The DOM of a PDF embedded alone on a line (`vault-media-plugin`), drawn
 * by `styles/vault-media.css`: the file's first page as a sheet peeking out
 * of the card, its name under it, and the whole card opens the file.
 */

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
  return base.replace(/\.pdf$/i, '') || base
}

/**
 * A PDF's card: its first page as a sheet over the card's tone, the name
 * under it. The page loads lazily and, when it can't be drawn (a locked PDF,
 * a host without Core Graphics), the card folds to its name row alone.
 */
export function pdfCard(fileName: string, url: string, open: () => void): HTMLElement {
  const card = element('div', 'kore-vault-media')
  card.dataset.kind = 'pdf'
  card.contentEditable = 'false'
  const title = pdfTitle(fileName)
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
  const stage = element('div', 'kore-vault-pdf-stage')
  const page = element('img', 'kore-vault-pdf-page')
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

  const badge = element('span', 'kore-vault-pdf-badge')
  badge.append(strokeGlyph(DOCUMENT_GLYPH, 'kore-vault-pdf-glyph'))
  const label = element('span', 'kore-vault-pdf-label')
  label.append(
    element('span', 'kore-vault-pdf-name', title),
    element('span', 'kore-vault-pdf-kind', 'PDF'),
  )
  const footer = element('div', 'kore-vault-pdf-footer')
  footer.append(badge, label, strokeGlyph(OPEN_GLYPH, 'kore-vault-pdf-open'))
  card.append(stage, footer)
  return card
}
