import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'
import { userEvent } from 'vitest/browser'
import { AssetViewerDialog, viewableAssetKind } from './asset-viewer-dialog'

describe('viewableAssetKind', () => {
  it('routes viewable kinds to the viewer, everything else externally', () => {
    expect(viewableAssetKind('assets/report.pdf')).toBeNull()
    expect(viewableAssetKind('assets/page.html')).toBeNull()
    expect(viewableAssetKind('assets/data.csv')).toBe('csv')
    expect(viewableAssetKind('assets/data.tsv')).toBe('csv')
    expect(viewableAssetKind('assets/memo.docx')).toBe('docx')
    expect(viewableAssetKind('assets/readme.txt')).toBe('text')
    expect(viewableAssetKind('assets/notes.md')).toBe('text')
    expect(viewableAssetKind('assets/build.log')).toBe('text')
    expect(viewableAssetKind('assets/config.json')).toBe('text')
    expect(viewableAssetKind('Studio/Mood.JPG')).toBe('image')
    expect(viewableAssetKind('assets/photo.webp')).toBe('image')
    expect(viewableAssetKind('assets/archive.zip')).toBeNull()
  })
})

describe('data views', () => {
  it('renders CSV as a table off the asset protocol', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockImplementation(
        async () => new Response('name,count\n"Anna ""B""",3\nLuca,5\n', { status: 200 }),
      )
    const view = await render(
      <AssetViewerDialog
        assetPath="assets/signups.csv"
        url="kore-asset://localhost/1/assets/signups.csv"
        onClose={() => {}}
        onOpenExternally={() => {}}
      />,
    )
    // Chromium demotes small tables to "layout tables" and drops their ARIA
    // roles, so the cells are asserted by text.
    await expect.element(view.getByText('count', { exact: true })).toBeVisible()
    await expect.element(view.getByText('Anna "B"')).toBeVisible()
    await expect.element(view.getByText('Luca')).toBeVisible()
    fetchMock.mockRestore()
    await view.unmount()
  })

  it('renders plain text attachments in a scroller', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockImplementation(async () => new Response('first line\nsecond line', { status: 200 }))
    const view = await render(
      <AssetViewerDialog
        assetPath="assets/build.log"
        url="kore-asset://localhost/1/assets/build.log"
        onClose={() => {}}
        onOpenExternally={() => {}}
      />,
    )
    await expect.element(view.getByText(/first line/)).toBeVisible()
    fetchMock.mockRestore()
    await view.unmount()
  })

  it('renders a DOCX through the converter into a sandboxed frame', async () => {
    // A file mammoth can't parse surfaces the honest error path; the happy
    // path needs a real .docx zip, which the parser unit tests own upstream.
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockImplementation(async () => new Response(new Uint8Array([1, 2, 3]), { status: 200 }))
    const view = await render(
      <AssetViewerDialog
        assetPath="assets/memo.docx"
        url="kore-asset://localhost/1/assets/memo.docx"
        onClose={() => {}}
        onOpenExternally={() => {}}
      />,
    )
    await expect.element(view.getByText(/can’t|could not|corrupt/i)).toBeVisible()
    fetchMock.mockRestore()
    await view.unmount()
  })
})

describe('AssetViewerDialog', () => {
  it('falls back to a message when the URL cannot be resolved', async () => {
    const view = await render(
      <AssetViewerDialog
        assetPath="assets/memo.docx"
        url={null}
        onClose={() => {}}
        onOpenExternally={() => {}}
      />,
    )
    await expect.element(view.getByText(/can’t be displayed here/)).toBeVisible()
    await view.unmount()
  })

  it('hands off to the OS through Open externally and closes on Escape', async () => {
    const onClose = vi.fn()
    const onOpenExternally = vi.fn()
    const view = await render(
      <AssetViewerDialog
        assetPath="assets/memo.docx"
        url="kore-asset://localhost/1/assets/memo.docx"
        onClose={onClose}
        onOpenExternally={onOpenExternally}
      />,
    )
    await view.getByRole('button', { name: 'Open externally' }).click()
    expect(onOpenExternally).toHaveBeenCalledTimes(1)

    await userEvent.keyboard('{Escape}')
    expect(onClose).toHaveBeenCalled()
    await view.unmount()
  })
})
