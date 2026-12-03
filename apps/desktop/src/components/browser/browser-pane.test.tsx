import { cleanup, render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { resetBrowserSessionForTests, setBrowserSessionUrl } from '@/lib/browser-session'

interface EmbedRect {
  x: number
  y: number
  width: number
  height: number
}

const browserEmbedShow = vi.hoisted(() =>
  vi.fn<(url: string | null, rect: EmbedRect) => Promise<void>>(),
)
const browserEmbedBounds = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedClose = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedHide = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedNavigate = vi.hoisted(() => vi.fn<(url: string) => Promise<void>>())
const browserEmbedBack = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedForward = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedReload = vi.hoisted(() => vi.fn<() => Promise<void>>())
const browserEmbedRead = vi.hoisted(() =>
  vi.fn<() => Promise<{ url: string; title: string; text: string; truncated: boolean }>>(),
)
const captureInboxSpool = vi.hoisted(() =>
  vi.fn<(name: string, json: string, generation: number) => Promise<void>>(),
)
const subscribeBrowserNavigated = vi.hoisted(() => vi.fn(async () => () => {}))
const isNativeShell = vi.hoisted(() => vi.fn(() => true))

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  browserEmbedShow,
  browserEmbedBounds,
  browserEmbedClose,
  browserEmbedHide,
  browserEmbedNavigate,
  browserEmbedBack,
  browserEmbedForward,
  browserEmbedReload,
  browserEmbedRead,
  captureInboxSpool,
  subscribeBrowserNavigated,
}))
vi.mock('@/lib/platform', () => ({
  isNativeShell,
}))
// The pane reads the graph context nullable-y; a default value stands in for
// the provider so Clip has a generation to pin.
vi.mock('@/providers/graph-context', async () => {
  const { createContext } = await import('react')
  return {
    GraphContext: createContext({ graph: { root: '/g', name: 'g', generation: 7 } }),
  }
})
const searchEngine = vi.hoisted(() => ({ current: 'duckduckgo' as 'duckduckgo' | 'google' }))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: { browserSearchEngine: searchEngine.current, browserOpenLinksInApp: true },
    updateSettings: () => {},
  }),
}))

const { BrowserPane, normalizeAddress } = await import('./browser-pane')

beforeEach(() => {
  vi.clearAllMocks()
  searchEngine.current = 'duckduckgo'
  isNativeShell.mockReturnValue(true)
  browserEmbedShow.mockResolvedValue(undefined)
  browserEmbedBounds.mockResolvedValue(undefined)
  browserEmbedNavigate.mockResolvedValue(undefined)
  browserEmbedClose.mockResolvedValue(undefined)
  browserEmbedHide.mockResolvedValue(undefined)
  browserEmbedBack.mockResolvedValue(undefined)
  browserEmbedForward.mockResolvedValue(undefined)
  browserEmbedReload.mockResolvedValue(undefined)
})

afterEach(() => {
  resetBrowserSessionForTests()
  cleanup()
})

describe('BrowserPane', () => {
  it('Clip to note spools the shown page as a link-capture envelope', async () => {
    browserEmbedRead.mockResolvedValue({
      url: 'https://example.com/post',
      title: 'A Post',
      text: 'Body text',
      truncated: false,
    })
    captureInboxSpool.mockResolvedValue(undefined)
    const view = await render(<BrowserPane />)
    await view.getByRole('button', { name: 'Clip to note' }).click()

    await vi.waitFor(() => expect(captureInboxSpool).toHaveBeenCalledOnce())
    const [name, json, generation] = captureInboxSpool.mock.calls[0]!
    expect(generation).toBe(7)
    const envelope = JSON.parse(json) as Record<string, unknown>
    expect(name).toBe(`${String(envelope['id'])}.json`)
    expect(envelope).toMatchObject({
      version: 1,
      url: 'https://example.com/post',
      title: 'A Post',
      contentText: 'Body text',
      source: 'in-app-browser',
    })
    await view.unmount()
  })

  it('a non-web page refuses to clip instead of spooling junk', async () => {
    browserEmbedRead.mockResolvedValue({
      url: 'about:blank',
      title: '',
      text: '',
      truncated: false,
    })
    const view = await render(<BrowserPane />)
    await view.getByRole('button', { name: 'Clip to note' }).click()

    await vi.waitFor(() => expect(browserEmbedRead).toHaveBeenCalled())
    expect(captureInboxSpool).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('docks the embedded webview over its host and closes it after unmount', async () => {
    const view = await render(<BrowserPane />)

    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalled())
    const [url, rect] = browserEmbedShow.mock.calls[0]!
    expect(url).toBe('https://duckduckgo.com/')
    expect(rect.width).toBeGreaterThan(0)

    await view.unmount()
    await vi.waitFor(() => expect(browserEmbedClose).toHaveBeenCalled())
  })

  it('opens a fresh session on the chosen engine, not always DuckDuckGo', async () => {
    searchEngine.current = 'google'
    const view = await render(<BrowserPane />)

    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalled())
    expect(browserEmbedShow.mock.calls[0]![0]).toBe('https://www.google.com/')
    await view.unmount()
  })

  it('keeps the session URL over the home page once the browser has navigated', async () => {
    searchEngine.current = 'google'
    setBrowserSessionUrl('https://example.com/a')
    const view = await render(<BrowserPane />)

    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalled())
    expect(browserEmbedShow.mock.calls[0]![0]).toBe('https://example.com/a')
    await view.unmount()
  })

  it('waits for a pending dock before closing an unmounted host', async () => {
    let releaseShow: () => void = () => {}
    browserEmbedShow.mockImplementationOnce(
      () =>
        new Promise<void>((resolve) => {
          releaseShow = resolve
        }),
    )
    const view = await render(<BrowserPane />)
    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalled())

    await view.unmount()
    await Promise.resolve()
    expect(browserEmbedClose).not.toHaveBeenCalled()

    releaseShow()
    await vi.waitFor(() => expect(browserEmbedClose).toHaveBeenCalledOnce())
  })

  it('hands the webview to a surviving pane instead of hiding it under it', async () => {
    const first = await render(<BrowserPane />)
    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(1))
    const second = await render(<BrowserPane />)
    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(2))

    // The newer owner unmounts while the first pane is still up: the
    // webview re-docks over the survivor, it is not closed.
    await second.unmount()
    await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(3))
    expect(browserEmbedClose).not.toHaveBeenCalled()

    await first.unmount()
    await vi.waitFor(() => expect(browserEmbedClose).toHaveBeenCalledTimes(1))
  })

  describe('app overlays over the page', () => {
    // Overlays live on document.body, outside what cleanup() unmounts. A
    // failed attempt must not leave one behind, or every retry of the same
    // test (and the next test) starts with the page already covered.
    const mounted: HTMLElement[] = []
    // The occlusion check runs on an animation frame. Frames are driven by
    // hand so the tests don't depend on when the engine paints (WebKit
    // throttles frames on a loaded runner).
    let frames = new Map<number, FrameRequestCallback>()
    let nextFrame = 0
    beforeEach(() => {
      frames = new Map()
      vi.stubGlobal('requestAnimationFrame', (callback: FrameRequestCallback): number => {
        nextFrame += 1
        frames.set(nextFrame, callback)
        return nextFrame
      })
      vi.stubGlobal('cancelAnimationFrame', (id: number) => frames.delete(id))
    })
    afterEach(() => {
      vi.unstubAllGlobals()
      for (const overlay of mounted.splice(0)) {
        overlay.remove()
      }
    })
    // Lets pending MutationObserver callbacks schedule their frame, then runs
    // every frame scheduled so far.
    const runFrame = async (): Promise<void> => {
      await Promise.resolve()
      const pending = [...frames.values()]
      frames.clear()
      for (const callback of pending) {
        callback(performance.now())
      }
    }
    // Runs frames until `assertion` holds: an overlay's move can settle over
    // a (reduced-motion, near-zero) transition before the check sees it.
    const untilFrame = (assertion: () => void): Promise<void> =>
      vi.waitFor(async () => {
        await runFrame()
        assertion()
      })

    // A fixed-position overlay standing in for a portaled menu or dialog.
    const mountOverlay = (role: string, style: Partial<CSSStyleDeclaration>): HTMLElement => {
      const overlay = document.createElement('div')
      overlay.setAttribute('role', role)
      Object.assign(overlay.style, { position: 'fixed', ...style })
      document.body.append(overlay)
      mounted.push(overlay)
      return overlay
    }
    const renderSized = () =>
      render(
        <div
          style={{ position: 'fixed', top: '0px', left: '0px', width: '600px', height: '400px' }}
        >
          <BrowserPane />
        </div>,
      )

    it('hides the page while a menu covers it and brings it back after', async () => {
      const view = await renderSized()
      await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(1))

      const menu = mountOverlay('menu', {
        top: '20px',
        left: '100px',
        width: '180px',
        height: '90px',
      })
      await untilFrame(() => expect(browserEmbedHide).toHaveBeenCalledOnce())

      menu.remove()
      await untilFrame(() => expect(browserEmbedShow).toHaveBeenCalledTimes(2))
      expect(browserEmbedHide).toHaveBeenCalledOnce()
      await view.unmount()
    })

    it('reacts when a mounted overlay moves over the page', async () => {
      const view = await renderSized()
      await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(1))

      // Mounted off the page first, then positioned over it, the way a
      // floating menu settles its position after mounting.
      const menu = mountOverlay('menu', {
        top: '500px',
        left: '700px',
        width: '180px',
        height: '90px',
      })
      await runFrame()
      expect(browserEmbedHide).not.toHaveBeenCalled()
      Object.assign(menu.style, { top: '20px', left: '100px' })
      await untilFrame(() => expect(browserEmbedHide).toHaveBeenCalledOnce())

      menu.remove()
      await view.unmount()
    })

    it('leaves the page up for overlays elsewhere and for toasts', async () => {
      const view = await renderSized()
      await vi.waitFor(() => expect(browserEmbedShow).toHaveBeenCalledTimes(1))

      const away = mountOverlay('menu', {
        top: '500px',
        left: '700px',
        width: '180px',
        height: '90px',
      })
      const toast = mountOverlay('dialog', {
        top: '300px',
        left: '300px',
        width: '200px',
        height: '60px',
      })
      toast.dataset['slot'] = 'toast'
      await runFrame()
      await runFrame()
      expect(browserEmbedHide).not.toHaveBeenCalled()

      away.remove()
      toast.remove()
      await view.unmount()
    })
  })

  it('resumes the session page instead of the default one', async () => {
    setBrowserSessionUrl('https://example.com/docs')
    const view = await render(<BrowserPane />)
    await vi.waitFor(() =>
      expect(browserEmbedShow.mock.calls[0]?.[0]).toBe('https://example.com/docs'),
    )
    await view.unmount()
  })

  it('navigates from the address bar, completing bare domains to https', async () => {
    const view = await render(<BrowserPane />)
    const address = view.getByRole('textbox', { name: 'Address' })
    await address.fill('example.com/path')
    await userEvent.keyboard('{Enter}')
    await vi.waitFor(() =>
      expect(browserEmbedNavigate).toHaveBeenCalledWith('https://example.com/path'),
    )
    await view.unmount()
  })

  it('drives history and reload through the shell', async () => {
    const view = await render(<BrowserPane />)
    await view.getByRole('button', { name: 'Back' }).click()
    await view.getByRole('button', { name: 'Forward' }).click()
    await view.getByRole('button', { name: 'Reload' }).click()
    expect(browserEmbedBack).toHaveBeenCalled()
    expect(browserEmbedForward).toHaveBeenCalled()
    expect(browserEmbedReload).toHaveBeenCalled()
    await view.unmount()
  })

  it('is honest outside the native shell', async () => {
    isNativeShell.mockReturnValue(false)
    const view = await render(<BrowserPane />)
    await expect
      .element(view.getByText('The built-in browser is available in the desktop app.'))
      .toBeVisible()
    expect(browserEmbedShow).not.toHaveBeenCalled()
    await view.unmount()
  })
})

describe('normalizeAddress', () => {
  it.each([
    ['https://example.com/a', 'https://example.com/a'],
    ['http://example.com', 'http://example.com'],
    ['example.com', 'https://example.com'],
    ['docs.rs/tauri', 'https://docs.rs/tauri'],
    ['rust child webview', 'https://duckduckgo.com/?q=rust%20child%20webview'],
    ['hello', 'https://duckduckgo.com/?q=hello'],
  ])('%s → %s', (raw, expected) => {
    expect(normalizeAddress(raw)).toBe(expected)
  })

  it('uses the chosen search engine for free text', () => {
    expect(normalizeAddress('hello', 'google')).toBe('https://www.google.com/search?q=hello')
    expect(normalizeAddress('hello', 'bing')).toBe('https://www.bing.com/search?q=hello')
  })

  it('refuses empty input and non-web schemes', () => {
    expect(normalizeAddress('   ')).toBeNull()
    expect(normalizeAddress('file:///etc/passwd')).toBeNull()
    expect(normalizeAddress('javascript:alert(1)')).toBeNull()
  })
})
