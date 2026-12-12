import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'
import { MobileScreenHeader } from './screen-header'

describe('MobileScreenHeader', () => {
  it('centers the title between balanced header action slots', async () => {
    const view = await render(
      <MobileScreenHeader
        title="Roadmap"
        onBack={vi.fn()}
        trailing={<button type="button" aria-label="More actions" />}
      />,
    )

    const header = view.container.querySelector('header')
    if (header === null) {
      throw new Error('expected a header')
    }
    // The header floats as a glass bar; the balanced grid row lives inside
    // it, under the safe-area padding the bar owns.
    expect(Array.from(header.classList)).toContain('mobile-glass-bar')
    const row = header.firstElementChild
    if (row === null) {
      throw new Error('expected the header row')
    }
    expect(Array.from(row.classList)).toContain('grid')
    expect(Array.from(row.classList)).toContain('h-11')
    expect(Array.from(row.classList)).toContain('grid-cols-[2.75rem_minmax(0,1fr)_2.75rem]')
    expect(Array.from(row.classList)).toContain('items-center')

    expect(
      Array.from(view.getByRole('heading', { name: 'Roadmap' }).element().classList),
    ).toContain('text-center')
  })

  it('shows the location while the title is empty, then the title once it is set', async () => {
    const view = await render(
      <MobileScreenHeader
        title=""
        accessibleTitle="Edit note"
        location={<nav aria-label="Folder">Readwise / Articles</nav>}
        onBack={vi.fn()}
      />,
    )

    await expect.element(view.getByRole('navigation', { name: 'Folder' })).toBeVisible()
    // The screen keeps its heading for assistive tech while the bar shows the path.
    await expect.element(view.getByRole('heading', { name: 'Edit note' })).toBeInTheDocument()

    await view.rerender(
      <MobileScreenHeader
        title="Roadmap"
        accessibleTitle="Edit note"
        location={<nav aria-label="Folder">Readwise / Articles</nav>}
        onBack={vi.fn()}
      />,
    )
    await expect.element(view.getByRole('heading', { name: 'Roadmap' })).toBeVisible()
    expect(view.container.querySelector('nav')).toBeNull()
  })

  it('keeps Back and the trailing control where the list pages have theirs', async () => {
    const view = await render(
      <div data-testid="screen" style={{ position: 'relative', width: 393, height: 200 }}>
        <MobileScreenHeader
          title="Roadmap"
          onBack={vi.fn()}
          trailing={<button type="button" aria-label="More actions" className="size-11" />}
        />
      </div>,
    )

    const screen = view.getByTestId('screen').element().getBoundingClientRect()
    const back = view.getByRole('button', { name: 'Back' }).element().getBoundingClientRect()
    const more = view
      .getByRole('button', { name: 'More actions' })
      .element()
      .getBoundingClientRect()
    const title = view.getByRole('heading', { name: 'Roadmap' }).element().getBoundingClientRect()
    // All notes, a folder and a type page: a 16px gutter with Back pulled 6px
    // out of it and the trailing control 8px, 4px under the safe area (0 here).
    expect(back.left - screen.left).toBe(10)
    expect(back.top - screen.top).toBe(4)
    expect(screen.right - more.right).toBe(8)
    expect(more.top - screen.top).toBe(4)
    // The pulls leave the title's column centered on the screen.
    expect((title.left + title.right) / 2).toBe((screen.left + screen.right) / 2)
  })
})
