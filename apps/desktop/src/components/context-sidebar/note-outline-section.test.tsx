import { render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { NoteOutlineSection } from './note-outline-section'

/**
 * The outline reads the rendered document, so these tests build the surface
 * the editor produces — a `.ProseMirror` root under `.kore-note-surface` —
 * rather than mocking a hook. That is the contract worth pinning: headings
 * nested in a blockquote or a list are quoted prose, not sections, and only
 * direct children of the root count.
 */
const surfaces: HTMLDivElement[] = []

function mountSurface(html: string, { inert = false } = {}): HTMLElement {
  const surface = document.createElement('div')
  surface.className = 'kore-note-surface'
  surface.inert = inert
  surface.innerHTML = `<div class="ProseMirror">${html}</div>`
  document.body.append(surface)
  surfaces.push(surface)
  return surface
}

beforeEach(() => {
  window.sessionStorage.clear()
})

afterEach(() => {
  for (const surface of surfaces.splice(0)) {
    surface.remove()
  }
})

describe('NoteOutlineSection', () => {
  it('renders nothing for a note with no headings', async () => {
    mountSurface('<p>Just prose.</p>')
    await render(<NoteOutlineSection />)
    expect(page.getByText('Outline').elements()).toHaveLength(0)
  })

  it('lists the section headings in order, leaving out the title line', async () => {
    mountSurface('<h1>Title</h1><h2>Alpha</h2><p>x</p><h2>Beta</h2><h3>Gamma</h3>')
    await render(<NoteOutlineSection />)

    await expect.element(page.getByText('Outline')).toBeInTheDocument()
    const items = page.getByRole('button').elements().slice(1) // [0] is the section header
    expect(items.map((item) => item.textContent)).toEqual(['Alpha', 'Beta', 'Gamma'])
  })

  it('ignores headings nested in quoted prose', async () => {
    // `> ## Meetings` is a quotation, not a section of this note — the same
    // rule `topLevelHeadings` applies to the parsed model.
    mountSurface(
      '<h2>Real</h2><blockquote><h2>Quoted</h2></blockquote><ul><li><h3>Listed</h3></li></ul>',
    )
    await render(<NoteOutlineSection />)

    await expect.element(page.getByRole('button', { name: 'Real' })).toBeInTheDocument()
    expect(page.getByRole('button', { name: 'Quoted' }).elements()).toHaveLength(0)
    expect(page.getByRole('button', { name: 'Listed' }).elements()).toHaveLength(0)
  })

  it('indents relative to the shallowest heading present', async () => {
    // A note whose top level is `##` must not render every entry inset.
    mountSurface('<h2>Top</h2><h3>Under</h3>')
    await render(<NoteOutlineSection />)

    const top = page.getByRole('button', { name: 'Top' }).element() as HTMLElement
    const under = page.getByRole('button', { name: 'Under' }).element() as HTMLElement
    expect(top.style.paddingLeft).toBe('0.5rem')
    expect(under.style.paddingLeft).toBe('1.25rem')
  })

  it('scrolls the clicked heading into view', async () => {
    mountSurface('<h1>Alpha</h1><h2>Beta</h2>')
    const scrollIntoView = vi.fn()
    const beta = document.querySelector('.ProseMirror > h2') as HTMLElement
    beta.scrollIntoView = scrollIntoView
    await render(<NoteOutlineSection />)

    await userEvent.click(page.getByRole('button', { name: 'Beta' }))
    expect(scrollIntoView).toHaveBeenCalled()
  })

  it('follows the document as headings change', async () => {
    const mounted = mountSurface('<h2>Alpha</h2>')
    await render(<NoteOutlineSection />)
    await expect.element(page.getByRole('button', { name: 'Alpha' })).toBeInTheDocument()

    mounted.querySelector('.ProseMirror')?.insertAdjacentHTML('beforeend', '<h2>Beta</h2>')
    await expect.element(page.getByRole('button', { name: 'Beta' })).toBeInTheDocument()
  })

  it('labels a heading with no text rather than rendering a blank row', async () => {
    mountSurface('<h2></h2>')
    await render(<NoteOutlineSection />)
    await expect.element(page.getByRole('button', { name: 'Untitled heading' })).toBeInTheDocument()
  })

  it('describes the note on screen, not a hidden tab mounted before it', async () => {
    // A pane keeps its other tabs mounted, hidden and inert. Opening a new
    // note puts its surface after theirs: the outline listed the old tab's
    // headings in the new note's Details.
    mountSurface('<h2>Other tab</h2>', { inert: true })
    mountSurface('<h2>On screen</h2>')
    await render(<NoteOutlineSection />)

    await expect.element(page.getByRole('button', { name: 'On screen' })).toBeInTheDocument()
    expect(page.getByRole('button', { name: 'Other tab' }).elements()).toHaveLength(0)
  })

  it('follows a switch between mounted tabs', async () => {
    const first = mountSurface('<h2>First</h2>')
    const second = mountSurface('<h2>Second</h2>', { inert: true })
    await render(<NoteOutlineSection />)
    await expect.element(page.getByRole('button', { name: 'First' })).toBeInTheDocument()

    // Only `inert` flips: no node is added or removed.
    first.inert = true
    second.inert = false
    await expect.element(page.getByRole('button', { name: 'Second' })).toBeInTheDocument()
    expect(page.getByRole('button', { name: 'First' }).elements()).toHaveLength(0)
  })
})
