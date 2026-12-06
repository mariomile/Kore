import { render } from 'vitest-browser-react'
import { describe, expect, it } from 'vitest'
import { HtmlPagePreview } from './html-page-preview'

const PAGE = `data:text/html,${encodeURIComponent('<title>T</title><h1>Hello</h1>')}`

describe('HtmlPagePreview', () => {
  it('runs the page sandboxed, shrunk to the cover, and drops the icon once it loads', async () => {
    const view = await render(
      <div style={{ width: 256, height: 160 }}>
        <HtmlPagePreview url={PAGE} fallback={<span>icon</span>} />
      </div>,
    )
    await expect.poll(() => view.container.querySelector('iframe')).not.toBeNull()
    const iframe = view.container.querySelector('iframe')!
    expect(iframe.getAttribute('sandbox')).toBe('allow-scripts')
    expect(iframe.tabIndex).toBe(-1)
    // Laid out at a laptop's width, scaled a pixel past the 256px cover.
    expect(iframe.style.width).toBe('1024px')
    expect(iframe.getBoundingClientRect().width).toBeCloseTo(257, 0)
    await expect.poll(() => view.container.textContent).not.toContain('icon')
    await view.unmount()
  })

  it('runs at most eight pages at once on the Mac, however many cards are on screen', async () => {
    const view = await render(
      <div style={{ display: 'flex', flexWrap: 'wrap', width: 900 }}>
        {Array.from({ length: 12 }, (_, index) => (
          <div key={index} style={{ width: 64, height: 40 }}>
            <HtmlPagePreview url={`${PAGE}#${index}`} fallback={<span>icon</span>} />
          </div>
        ))}
      </div>,
    )
    await expect.poll(() => view.container.querySelectorAll('iframe').length).toBe(8)
    await view.unmount()
  })
})
