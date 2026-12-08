import { render } from 'vitest-browser-react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { describe, expect, it, vi } from 'vitest'
import type { PdfPageSize } from '@kore/core'

const pdfPages = vi.fn<(path: string, generation: number) => Promise<PdfPageSize[]>>()
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  assetUrl: (_generation: number, path: string) => `kore-asset://localhost/1/${path}`,
  pdfPages: async (path: string, generation: number) => await pdfPages(path, generation),
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 } }),
}))
const openAsset = vi.fn()
vi.mock('@/editor/use-asset-persistence', () => ({
  useAssetPersistence: () => ({ openAsset }),
}))

const mobile = vi.hoisted(() => ({ value: false }))
vi.mock('@/lib/platform-surface', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/platform-surface')>()),
  isMobileSurface: () => mobile.value,
}))
const back = vi.fn()
vi.mock('@/routing/router', () => ({
  useRouter: () => ({ navigate: vi.fn(), back, canBack: true }),
}))

const { PdfFileScreen } = await import('./pdf-file-screen')

function screen(path: string): React.ReactElement {
  return (
    <QueryClientProvider client={new QueryClient()}>
      <PdfFileScreen path={path} />
    </QueryClientProvider>
  )
}

describe('PdfFileScreen', () => {
  it('reads the PDF in the webview’s own viewer on the Mac, named without its extension', async () => {
    const view = await render(screen('Papers/Attention.pdf'))
    await expect.element(view.getByRole('heading', { name: 'Attention' })).toBeVisible()
    const frame = view.getByTitle('Attention').element()
    expect(frame.getAttribute('src')).toBe('kore-asset://localhost/1/Papers/Attention.pdf')
    // The webview's PDF viewer does not run inside a sandboxed frame.
    expect(frame.hasAttribute('sandbox')).toBe(false)
    expect(pdfPages).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('stacks every page on iPhone, each shaped before it loads, and a tap opens Quick Look', async () => {
    mobile.value = true
    pdfPages.mockResolvedValue([
      { width: 612, height: 792 },
      { width: 792, height: 612 },
    ])
    const view = await render(screen('Papers/Attention.pdf'))
    const second = view.getByRole('button', { name: 'Attention, page 2 of 2. Open to zoom' })
    await expect.element(second).toBeInTheDocument()
    expect(pdfPages).toHaveBeenCalledWith('Papers/Attention.pdf', 1)
    expect((second.element() as HTMLElement).style.aspectRatio).toBe('792 / 612')
    const picture = second.element().querySelector('img')
    expect(picture?.getAttribute('src')).toBe(
      'kore-asset://localhost/1/Papers/Attention.pdf?kore-pdf-page=2',
    )
    await expect.element(view.getByText('1 / 2')).toBeInTheDocument()
    await view.getByRole('button', { name: 'Attention, page 1 of 2. Open to zoom' }).click()
    expect(openAsset).toHaveBeenCalledWith('Papers/Attention.pdf')
    await view.getByRole('button', { name: 'Back' }).click()
    expect(back).toHaveBeenCalledOnce()
    mobile.value = false
    await view.unmount()
  })

  it('offers Quick Look when the pages can’t be drawn here', async () => {
    mobile.value = true
    pdfPages.mockResolvedValue([])
    const view = await render(screen('Locked.pdf'))
    await expect.element(view.getByText('This PDF can’t be shown here.')).toBeVisible()
    await view.getByRole('button', { name: 'Open', exact: true }).click()
    expect(openAsset).toHaveBeenCalledWith('Locked.pdf')
    mobile.value = false
    await view.unmount()
  })
})
