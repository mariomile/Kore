import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/platform-surface', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/platform-surface')>()),
  isMobileSurface: () => true,
}))

const { HtmlPagePreview } = await import('./html-page-preview')

const PAGE = `data:text/html,${encodeURIComponent('<title>T</title><h1>Hello</h1>')}`

describe('HtmlPagePreview on iPhone', () => {
  it('runs only cards at least half visible between the header and the tab bar', async () => {
    const view = await render(
      <div
        data-near-viewport-scroller
        style={{ height: 400, overflowY: 'auto', paddingTop: 50, paddingBottom: 80 }}
      >
        {Array.from({ length: 4 }, (_, index) => (
          // 100px cards from y=50: 50-150 and 150-250 are in the band (50-320),
          // 250-350 is 70% in, 350-450 sits under the tab bar.
          <div key={index} data-testid={`card-${index}`} style={{ width: 160, height: 100 }}>
            <HtmlPagePreview url={`${PAGE}#${index}`} fallback={<span>icon</span>} />
          </div>
        ))}
      </div>,
    )
    const live = (index: number) =>
      view.getByTestId(`card-${index}`).element().querySelector('iframe') !== null
    await expect.poll(() => [0, 1, 2].map(live)).toEqual([true, true, true])
    expect(live(3)).toBe(false)
    await view.unmount()
  })
})
