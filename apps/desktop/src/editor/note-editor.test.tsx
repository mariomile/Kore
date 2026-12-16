import { createRef, useLayoutEffect, type ReactElement } from 'react'
import { openUrl } from '@tauri-apps/plugin-opener'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { dispatchDeepLink } from '@/lib/deep-links/intake'
import { setPlatformSurface } from '@/lib/platform-surface'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import { pasteFiles } from '@/test-utils/file-events'
import '@/test-utils/locator'
import { hover, unhover } from '@/test-utils/mouse'
import { NoteEditor, type NoteEditorHandle } from './note-editor'

const openBrowserWindow = vi.hoisted(() => vi.fn(async () => {}))
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  openBrowserWindow,
}))
vi.mock('@tauri-apps/plugin-opener', () => ({
  openUrl: vi.fn(async () => {}),
}))

vi.mock('@/lib/deep-links/intake', () => ({
  dispatchDeepLink: vi.fn(),
}))

const pmRoot = page.locate('.ProseMirror')

const IMAGE_NOTE = 'A photo\n\n![Cat](assets/cat.png)'

function slashPseudo(element: Element, which: '::before' | '::after'): string {
  return getComputedStyle(element, which).content.replaceAll('"', '')
}

function renderEditor(
  openAsset: (path: string) => Promise<void> | void = vi.fn(async () => {}),
): ReturnType<typeof render> {
  return render(
    <NoteEditor
      initialContent={IMAGE_NOTE}
      resolveImageUrl={(src) => (src === 'assets/cat.png' ? 'asset://cat.png' : null)}
      resolveAssetOpenPath={(src) => (src === 'assets/cat.png' ? 'assets/cat.png' : null)}
      openAsset={openAsset}
    />,
  )
}

function firePointer(element: Element, type: string, init: PointerEventInit): void {
  element.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, ...init }))
}

function clickGrip(element: Element): void {
  firePointer(element, 'pointerdown', {
    button: 0,
    buttons: 1,
    isPrimary: true,
    pointerId: 1,
    pointerType: 'mouse',
  })
  firePointer(element, 'pointerup', {
    button: 0,
    buttons: 0,
    isPrimary: true,
    pointerId: 1,
    pointerType: 'mouse',
  })
  element.dispatchEvent(new MouseEvent('click', { bubbles: true, button: 0, cancelable: true }))
}

afterEach(() => {
  setPlatformSurface({ touchEditor: false, mobileApp: false })
  vi.clearAllMocks()
})

describe('NoteEditor markdown syntax mode', () => {
  it('hides markdown syntax by default', async () => {
    await render(<NoteEditor initialContent="Hello" />)
    await expect.element(pmRoot).toHaveAttribute('data-mark-mode', 'hide')
  })

  it('applies an explicit markdown syntax mode', async () => {
    await render(<NoteEditor initialContent="Hello" markMode="show" />)
    await expect.element(pmRoot).toHaveAttribute('data-mark-mode', 'show')
  })
})

describe('NoteEditor history', () => {
  it('undoes typing with the platform shortcut', async () => {
    const handleRef = createRef<NoteEditorHandle>()
    await render(<NoteEditor initialContent="Hello" handleRef={handleRef} />)

    await pmRoot.click()
    await userEvent.keyboard('{End} world')
    await expect.poll(() => handleRef.current?.getMarkdown()).toBe('Hello world\n')

    const undoShortcut = /Mac|iPhone|iPad/.test(navigator.platform)
      ? '{Meta>}z{/Meta}'
      : '{Control>}z{/Control}'
    await userEvent.keyboard(undoShortcut)
    await expect.poll(() => handleRef.current?.getMarkdown()).toBe('Hello\n')
  })
})

describe('NoteEditor wiki-link hover card', () => {
  it('does not mount the optional card without a host renderer', async () => {
    await render(<NoteEditor initialContent="see [[Note]] here" />)
    await pmRoot.getByTestId('wikilink').hover()
    await expect.element(pmRoot.getByTestId('wikilink')).toBeVisible()
    await expectLocatorToHaveCount(page.getByTestId('wikilink-hover-card'), 0)
  })

  it('shows the host-rendered card body when a wiki link is hovered', async () => {
    // A card opens for a pointer that moved onto its link, and the test
    // before left the pointer on this very spot.
    await unhover()
    await render(
      <NoteEditor
        initialContent="see [[Note]] here"
        renderWikilinkHoverCard={() => <div data-testid="kore-hover-body">Preview</div>}
      />,
    )
    await pmRoot.getByTestId('wikilink').hover()
    await expect.element(page.getByTestId('kore-hover-body'), { timeout: 5_000 }).toBeVisible()
  })
})

describe('NoteEditor time format', () => {
  it('inserts a 12-hour time through /now by default', async () => {
    const handleRef = createRef<NoteEditorHandle>()
    await render(<NoteEditor initialContent="" handleRef={handleRef} />)

    await pmRoot.click()
    await userEvent.keyboard('/now')
    await expect.element(page.getByRole('option', { name: /now/i })).toBeVisible()
    await userEvent.keyboard('{Enter}')

    await vi.waitFor(() => {
      expect(handleRef.current?.getMarkdown()).toMatch(/^\d{1,2}:\d{2}(am|pm)\n$/)
    })
  })

  it("maps the 24h setting to meowdown's 24-hour clock", async () => {
    const handleRef = createRef<NoteEditorHandle>()
    await render(<NoteEditor initialContent="" timeFormat="24h" handleRef={handleRef} />)

    await pmRoot.click()
    await userEvent.keyboard('/now')
    await expect.element(page.getByRole('option', { name: /now/i })).toBeVisible()
    await userEvent.keyboard('{Enter}')

    await vi.waitFor(() => {
      expect(handleRef.current?.getMarkdown()).toMatch(/^\d{2}:\d{2}\n$/)
    })
  })
})

describe('NoteEditor slash menu', () => {
  it('groups the slash menu into Notion-style sections', async () => {
    const view = await render(<NoteEditor initialContent="" />)
    await pmRoot.click()
    const selectAll = /Mac|iPhone|iPad/.test(navigator.platform)
      ? '{Meta>}a{/Meta}'
      : '{Control>}a{/Control}'

    await userEvent.keyboard('/heading')
    const heading1 = page.locate('[data-testid="slash-menu"] [value="Heading 1 h1"]')
    await expect.element(heading1).toBeVisible()
    expect(slashPseudo(heading1.element(), '::after')).toContain('Basic blocks')
    expect(slashPseudo(heading1.element(), '::before')).toContain('H1')
    await expect
      .element(page.locate('[data-testid="slash-menu"] [value="Bullet list"]'))
      .not.toBeVisible()

    await userEvent.keyboard(`{Escape}${selectAll}/list`)
    const bullet = page.locate('[data-testid="slash-menu"] [value="Bullet list"]')
    await expect.element(bullet).toBeVisible()
    expect(slashPseudo(bullet.element(), '::after')).toContain('Lists')
    await expect.element(heading1).not.toBeVisible()

    await userEvent.keyboard(`{Escape}${selectAll}/table`)
    const table = page.locate('[data-testid="slash-menu"] [value="Table"]')
    await expect.element(table).toBeVisible()
    expect(slashPseudo(table.element(), '::after')).toContain('Media')
    await expect.element(heading1).not.toBeVisible()
    await view.unmount()
  })

  it('keeps consecutive slash rows from overlapping', async () => {
    const view = await render(<NoteEditor initialContent="" />)
    await pmRoot.click()
    const selectAll = /Mac|iPhone|iPad/.test(navigator.platform)
      ? '{Meta>}a{/Meta}'
      : '{Control>}a{/Control}'

    await userEvent.keyboard('/heading')
    const heading1 = page.locate('[data-testid="slash-menu"] [value="Heading 1 h1"]:not([hidden])')
    const heading2 = page.locate('[data-testid="slash-menu"] [value="Heading 2 h2"]:not([hidden])')
    await expect.element(heading1).toBeVisible()
    await expect.element(heading2).toBeVisible()
    expect(heading2.element().getBoundingClientRect().top).toBeGreaterThanOrEqual(
      heading1.element().getBoundingClientRect().bottom,
    )

    await userEvent.keyboard(`{Escape}${selectAll}/list`)
    const bullet = page.locate('[data-testid="slash-menu"] [value="Bullet list"]:not([hidden])')
    const ordered = page.locate('[data-testid="slash-menu"] [value="Ordered list"]:not([hidden])')
    await expect.element(bullet).toBeVisible()
    await expect.element(ordered).toBeVisible()
    expect(ordered.element().getBoundingClientRect().top).toBeGreaterThanOrEqual(
      bullet.element().getBoundingClientRect().bottom,
    )
    await view.unmount()
  })
})

describe('NoteEditor block handle actions', () => {
  it('opens block actions from the grip and converts the block', async () => {
    await unhover()
    const handleRef = createRef<NoteEditorHandle>()
    await render(
      <NoteEditor
        initialContent="Hello"
        blockHandle={true}
        handleRef={handleRef}
        onSelectionMenuSearch={() => []}
      />,
    )
    await hover(pmRoot.getByText('Hello'))
    const blockHandle = page.getByTestId('block-handle-drag')
    await expect.element(blockHandle).toBeVisible()
    clickGrip(blockHandle.element())

    const menu = page.getByTestId('block-handle-menu')
    await expect.element(menu).toBeVisible()
    await expect.element(menu.getByRole('menuitem', { name: 'Ask AI' })).toBeVisible()
    await expect.element(menu.getByRole('menuitem', { name: 'Duplicate' })).toBeVisible()
    await expect.element(menu.getByRole('menuitem', { name: 'Delete' })).toBeVisible()

    await menu.getByRole('menuitem', { name: 'Duplicate' }).click()
    await expect.poll(() => handleRef.current?.getMarkdown()).toBe('Hello\n\nHello\n')
  })

  it('keeps the block menu open while the Turn into submenu is hovered', async () => {
    await unhover()
    await render(<NoteEditor initialContent="Hello" blockHandle={true} />)
    await hover(pmRoot.getByText('Hello'))
    const blockHandle = page.getByTestId('block-handle-drag')
    await expect.element(blockHandle).toBeVisible()
    clickGrip(blockHandle.element())

    const menu = page.getByTestId('block-handle-menu')
    await expect.element(menu).toBeVisible()
    await menu.getByRole('menuitem', { name: 'Turn into' }).hover()
    await expect.element(page.getByRole('menuitem', { name: 'Heading 1' })).toBeVisible()
    await expect.element(menu).toBeVisible()
  })

  it('closes the block menu on a second grip click', async () => {
    await unhover()
    await render(<NoteEditor initialContent="Hello" blockHandle={true} />)
    await hover(pmRoot.getByText('Hello'))
    const blockHandle = page.getByTestId('block-handle-drag')
    await expect.element(blockHandle).toBeVisible()
    clickGrip(blockHandle.element())

    const menu = page.getByTestId('block-handle-menu')
    await expect.element(menu).toBeVisible()

    await hover(pmRoot.getByText('Hello'))
    const grip = page.getByTestId('block-handle-drag')
    await expect.element(grip).toBeVisible()
    clickGrip(grip.element())
    await expectLocatorToHaveCount(page.getByTestId('block-handle-menu'), 0)
  })
})

describe('NoteEditor smooth caret animation', () => {
  it('places the caret immediately on block clicks and keeps keyboard gliding', async () => {
    await render(<NoteEditor initialContent={'First block\n\nSecond block'} />)
    await page.getByText('First block', { exact: true }).click()
    const caret = page.getByTestId('virtual-caret')
    await expect.element(caret).toBeVisible()
    const element = caret.element()
    const style = document.createElement('style')
    // Keep transitions measurable despite the test browser's reduced-motion setting.
    style.textContent = '.md-virtual-caret { transition: left 10s linear, top 10s linear; }'
    element.parentElement?.append(style)
    element.getBoundingClientRect()

    await page.getByText('Second block', { exact: true }).click()
    expect(
      element.getAnimations().filter((animation) => animation instanceof CSSTransition),
    ).toHaveLength(0)

    await userEvent.keyboard('{ArrowLeft}')
    expect(element.getAnimations().some((animation) => animation instanceof CSSTransition)).toBe(
      true,
    )
  })

  it('enables the caret glide by default', async () => {
    await render(<NoteEditor initialContent="Hello" />)
    await pmRoot.click()
    const caret = page.getByTestId('virtual-caret')
    await expect.element(caret).toBeVisible()
    expect(getComputedStyle(caret.element()).getPropertyValue('--meowdown-caret-glide')).toBe(
      '80ms',
    )
  })

  it('disables the caret glide when smooth caret animation is off', async () => {
    await render(<NoteEditor initialContent="Hello" smoothCaretAnimation={false} />)
    await pmRoot.click()
    const caret = page.getByTestId('virtual-caret')
    await expect.element(caret).toBeVisible()
    expect(getComputedStyle(caret.element()).getPropertyValue('--meowdown-caret-glide')).toBe('0ms')
  })
})

describe('NoteEditor touch-surface input hygiene', () => {
  it('passes the spellcheck setting through on desktop', async () => {
    await render(<NoteEditor initialContent="Hello" spellCheck={true} />)
    await expect.element(pmRoot).toBeVisible()
    const editable = pmRoot.element()
    expect(editable).toBeInstanceOf(HTMLElement)
    await expect.poll(() => (editable as HTMLElement).spellcheck).toBe(true)
  })

  it('pins spellcheck off on the touch surface (iOS smart-punctuation gate)', async () => {
    setPlatformSurface({ touchEditor: true })
    await render(<NoteEditor initialContent="Hello" spellCheck={true} />)
    await expect.element(pmRoot).toBeVisible()
    const editable = pmRoot.element()
    expect(editable).toBeInstanceOf(HTMLElement)

    // meowdown's spell-check extension applies its value on the first input,
    // not on mount, so type one character before reading the pinned state.
    await pmRoot.click()
    await userEvent.keyboard('x')
    await expect.poll(() => (editable as HTMLElement).spellcheck).toBe(false)
  })

  it('shows the block handle on hover on desktop', async () => {
    // Park the mouse first: the pointer position persists across tests, and the
    // block handle only opens on pointer events, so the hover below must be a
    // real movement into the fresh editor.
    await unhover()
    await render(<NoteEditor initialContent="Hello" blockHandle={true} />)
    await hover(pmRoot.getByText('Hello'))
    await expect.element(page.getByTestId('block-handle')).toBeVisible()
  })

  it('pins the block handle off on the touch surface', async () => {
    setPlatformSurface({ touchEditor: true })
    await unhover()
    await render(<NoteEditor initialContent="Hello" blockHandle={true} />)
    await hover(pmRoot.getByText('Hello'))
    await expect.element(pmRoot.getByText('Hello')).toBeVisible()
    await expectLocatorToHaveCount(page.getByTestId('block-handle'), 0)
  })

  it('sets explicit input traits on the contenteditable on the touch surface', async () => {
    setPlatformSurface({ touchEditor: true })
    await render(<NoteEditor initialContent="Hello" />)
    await expect.element(pmRoot).toHaveAttribute('autocapitalize', 'sentences')
    await expect.element(pmRoot).toHaveAttribute('autocorrect', 'on')
  })

  it('leaves the contenteditable untouched on desktop', async () => {
    await render(<NoteEditor initialContent="Hello" />)
    await expect.element(pmRoot).toBeVisible()
    await expect.element(pmRoot).not.toHaveAttribute('autocapitalize')
    await expect.element(pmRoot).not.toHaveAttribute('autocorrect')
  })
})

describe('NoteEditor tag click', () => {
  it('forwards a clicked tag name, without the leading #', async () => {
    const onTagClick = vi.fn()
    await render(<NoteEditor initialContent="see #book here" onTagClick={onTagClick} />)

    await pmRoot.getByText('#book').click()
    await vi.waitFor(() => {
      expect(onTagClick).toHaveBeenCalledWith('book', expect.anything(), 0)
    })
  })

  it('reports the exact source line for a clicked repeated tag', async () => {
    const onTagClick = vi.fn()
    await render(
      <NoteEditor initialContent={'Same idea #idea\n\nSame idea #idea'} onTagClick={onTagClick} />,
    )

    await pmRoot.getByText('#idea').nth(1).click()
    await vi.waitFor(() => {
      expect(onTagClick).toHaveBeenCalledWith('idea', expect.anything(), 2)
    })
  })
})

describe('NoteEditor image lightbox', () => {
  it('opens a lightbox from an inline image and closes on Escape', async () => {
    const original = 'kore-asset://localhost/1/assets/cat.jpg'
    await render(
      <NoteEditor
        initialContent={'![Cat](assets/cat.jpg)<!-- {"width":800,"height":500} -->'}
        resolveImageUrl={() => original}
      />,
    )
    const image = pmRoot.getByAltText('Cat')
    await expect.element(image).toHaveAttribute('src', original + '?kore-inline')
    await expect.element(image).toHaveAttribute('loading', 'lazy')
    expect(image.element().parentElement?.getAttribute('data-aspect-ratio')).toBe('1.6')
    await image.click()
    const dialog = page.getByRole('dialog', { name: 'Image preview' })
    await expect.element(dialog).toBeVisible()
    const preview = dialog.locate('img')
    expect(preview.element()).toHaveProperty('src', original)

    await userEvent.keyboard('{Escape}')
    await expectLocatorToHaveCount(page.getByRole('dialog'), 0)
  })

  it('leaves a picture to its block while blocks are selected', async () => {
    await renderEditor()
    pmRoot.element().setAttribute('data-block-selecting', '')

    await pmRoot.getByAltText('Cat').click()
    await expectLocatorToHaveCount(page.getByRole('dialog'), 0)
  })

  it('opens a local image through the graph asset opener', async () => {
    const openImage = vi.fn(async () => {})
    await renderEditor(openImage)

    await pmRoot.getByAltText('Cat').click()
    await page.getByRole('button', { name: 'Open' }).click()
    await vi.waitFor(() => {
      expect(openImage).toHaveBeenCalledWith('assets/cat.png')
    })
  })

  it('keeps the image opener inside iOS safe-area bounds', async () => {
    await renderEditor()

    await pmRoot.getByAltText('Cat').click()
    const opener = page.getByRole('button', { name: 'Open' })
    await expect.element(opener).toBeVisible()
    expect(opener.element().parentElement?.className).toContain(
      'top-[max(env(safe-area-inset-top),1rem)]',
    )
    expect(opener.element().parentElement?.className).toContain(
      'right-[max(env(safe-area-inset-right),1rem)]',
    )
  })

  it('shows mobile close chrome inside iOS safe-area bounds', async () => {
    setPlatformSurface({ mobileApp: true })
    await renderEditor()

    await pmRoot.getByAltText('Cat').click()
    const close = page.getByRole('button', { name: 'Close', exact: true })
    await expect.element(close).toBeVisible()
    expect(close.element().parentElement?.className).toContain(
      'top-[max(env(safe-area-inset-top),1rem)]',
    )
    expect(close.element().parentElement?.className).toContain(
      'left-[max(env(safe-area-inset-left),1rem)]',
    )
    await expect
      .element(page.getByRole('dialog', { name: 'Image preview' }).locate('.bg-scrim'))
      .toBeInTheDocument()
  })

  it('dismisses the mobile image lightbox with a downward drag', async () => {
    setPlatformSurface({ mobileApp: true })
    await renderEditor()

    await pmRoot.getByAltText('Cat').click()
    const preview = page.getByRole('button', { name: 'Close image preview' })
    await expect.element(preview).toBeVisible()
    const image = preview.locate('img').element()
    expect(image).toBeInstanceOf(HTMLImageElement)

    firePointer(preview.element(), 'pointerdown', {
      pointerId: 1,
      isPrimary: true,
      pointerType: 'touch',
      clientX: 180,
      clientY: 120,
    })
    firePointer(preview.element(), 'pointermove', { pointerId: 1, clientX: 182, clientY: 190 })
    firePointer(preview.element(), 'pointermove', { pointerId: 1, clientX: 183, clientY: 260 })
    await vi.waitFor(() => {
      expect(preview.locate('img').element()).toHaveProperty(
        'style.transform',
        expect.stringContaining(', 70px,'),
      )
    })

    firePointer(preview.element(), 'pointermove', { pointerId: 1, clientX: 184, clientY: 520 })
    firePointer(preview.element(), 'pointerup', { pointerId: 1, clientX: 184, clientY: 520 })

    await expectLocatorToHaveCount(page.getByRole('dialog'), 0, { timeout: 5_000 })
  })

  it('uses the opener captured when the lightbox opens', async () => {
    const firstOpenImage = vi.fn(async () => {})
    const secondOpenImage = vi.fn(async () => {})
    const screen = await renderEditor(firstOpenImage)

    await pmRoot.getByAltText('Cat').click()
    await expect.element(page.getByRole('dialog', { name: 'Image preview' })).toBeVisible()

    await screen.rerender(
      <NoteEditor
        initialContent={IMAGE_NOTE}
        resolveImageUrl={(src) => (src === 'assets/cat.png' ? 'asset://cat.png' : null)}
        resolveAssetOpenPath={(src) => (src === 'assets/cat.png' ? 'assets/cat.png' : null)}
        openAsset={secondOpenImage}
      />,
    )

    await page.getByRole('button', { name: 'Open' }).click()
    await vi.waitFor(() => {
      expect(firstOpenImage).toHaveBeenCalledWith('assets/cat.png')
    })
    expect(secondOpenImage).not.toHaveBeenCalled()
  })

  it('hides the Open button when no opener is provided', async () => {
    await render(
      <NoteEditor
        initialContent={IMAGE_NOTE}
        resolveImageUrl={(src) => (src === 'assets/cat.png' ? 'asset://cat.png' : null)}
        resolveAssetOpenPath={(src) => (src === 'assets/cat.png' ? 'assets/cat.png' : null)}
      />,
    )

    await pmRoot.getByAltText('Cat').click()
    await expect.element(page.getByRole('dialog', { name: 'Image preview' })).toBeVisible()
    await expectLocatorToHaveCount(page.getByRole('button', { name: 'Open' }), 0)
  })

  it('skips rendering an image whose source cannot be resolved', async () => {
    await render(
      <NoteEditor
        initialContent={'![Cat](assets/cat.png)\n\n![X](https://blocked.example/x.png)'}
        resolveImageUrl={(src) => (src === 'assets/cat.png' ? 'asset://cat.png' : null)}
      />,
    )

    await expect.element(pmRoot.getByAltText('Cat')).toBeInTheDocument()
    await expectLocatorToHaveCount(pmRoot.locate('img'), 1)
  })
})

describe('NoteEditor link opening', () => {
  it('opens web links through the in-app browser window', async () => {
    await render(<NoteEditor initialContent="see [Docs](https://example.com) here" />)

    await pmRoot.getByRole('link').click()
    await vi.waitFor(() => {
      expect(openBrowserWindow).toHaveBeenCalledWith('https://example.com')
    })
    expect(openUrl).not.toHaveBeenCalled()
  })

  it('opens a custom app scheme link via the URL opener', async () => {
    await render(
      <NoteEditor initialContent="[note](x-devonthink-item://40C88434-68B6-4DCB) here" />,
    )

    await pmRoot.getByRole('link').click()
    await vi.waitFor(() => {
      expect(openUrl).toHaveBeenCalledWith('x-devonthink-item://40C88434-68B6-4DCB')
    })
  })

  it('drops an unsafe scheme link without opening anything', async () => {
    await render(<NoteEditor initialContent="[secret](file:///etc/passwd) here" />)

    await pmRoot.getByRole('link').click()
    await expect.element(pmRoot.getByRole('link')).toBeVisible()
    expect(openUrl).not.toHaveBeenCalled()
    expect(dispatchDeepLink).not.toHaveBeenCalled()
  })

  it('opens an assets/ link through the graph asset opener, not the URL opener', async () => {
    const openAsset = vi.fn(async () => {})
    await render(
      <NoteEditor
        initialContent="[cat](assets/cat.png) here"
        resolveAssetOpenPath={(src) => (src === 'assets/cat.png' ? 'assets/cat.png' : null)}
        openAsset={openAsset}
      />,
    )

    await pmRoot.getByRole('link').click()
    await vi.waitFor(() => {
      expect(openAsset).toHaveBeenCalledWith('assets/cat.png')
    })
    expect(openUrl).not.toHaveBeenCalled()
  })

  it('routes a kore:// link through the in-app deep-link intake, not the URL opener', async () => {
    await render(<NoteEditor initialContent="[note](kore://note/abc123) here" />)

    await pmRoot.getByRole('link').click()
    await vi.waitFor(() => {
      expect(dispatchDeepLink).toHaveBeenCalledWith('kore://note/abc123')
    })
    expect(openUrl).not.toHaveBeenCalled()
  })

  it('⌘-click dispatches a kore:// link in place', async () => {
    await render(<NoteEditor initialContent="[note](kore://note/abc123) here" />)

    await pmRoot.getByRole('link').click({ modifiers: ['ControlOrMeta'] })
    await vi.waitFor(() => {
      expect(dispatchDeepLink).toHaveBeenCalledWith('kore://note/abc123')
    })
  })
})

describe('NoteEditor file pills', () => {
  const claimAssets = ({ href }: { href: string }) => href.startsWith('assets/')

  it('renders a claimed link as a pill with its resolved size', async () => {
    await render(
      <NoteEditor
        initialContent="[report.pdf](assets/report.pdf)"
        resolveFileLink={claimAssets}
        resolveFileInfo={() => Promise.resolve({ size: 1_400_000 })}
      />,
    )

    const pill = pmRoot.getByTestId('file-pill')
    await expect.element(pill).toHaveTextContent('report.pdf')
    await expect.element(pmRoot.getByTestId('file-pill-size')).toHaveTextContent('1.4 MB')
  })

  it('leaves links as links when the host claims no file links', async () => {
    await render(<NoteEditor initialContent="[report.pdf](assets/report.pdf)" />)

    await expect.element(pmRoot.getByRole('link')).toBeInTheDocument()
    await expectLocatorToHaveCount(pmRoot.getByTestId('file-pill'), 0)
  })

  it('opens a clicked assets/ pill through the graph asset opener, not the URL opener', async () => {
    const openAsset = vi.fn(async () => {})
    await render(
      <NoteEditor
        initialContent="[cat.png](assets/cat.png)"
        resolveFileLink={claimAssets}
        resolveAssetOpenPath={(src) => (src === 'assets/cat.png' ? 'assets/cat.png' : null)}
        openAsset={openAsset}
      />,
    )

    await pmRoot.getByTestId('file-pill').click()
    await vi.waitFor(() => {
      expect(openAsset).toHaveBeenCalledWith('assets/cat.png')
    })
    expect(openUrl).not.toHaveBeenCalled()
  })
})

describe('NoteEditor file paste', () => {
  it('persists a pasted file through saveFile and inserts its destination', async () => {
    const handleRef = createRef<NoteEditorHandle>()
    const saveFile = vi.fn(async () => 'assets/report.pdf')
    await render(
      <NoteEditor
        initialContent=""
        handleRef={handleRef}
        saveFile={saveFile}
        resolveFileLink={({ href }) => href.startsWith('assets/')}
      />,
    )
    await expect.element(pmRoot).toBeInTheDocument()

    const pasted = new File([new Uint8Array(4)], 'q3.pdf', { type: 'application/pdf' })
    pasteFiles(pmRoot.element(), [pasted])

    await expect.element(pmRoot.getByTestId('file-pill')).toHaveTextContent('q3.pdf')
    expect(saveFile).toHaveBeenCalledExactlyOnceWith(pasted)
    expect(handleRef.current?.getMarkdown()).toBe('[q3.pdf](assets/report.pdf)\n')
  })

  it('declines the paste when saveFile returns null', async () => {
    const handleRef = createRef<NoteEditorHandle>()
    const saveFile = vi.fn(async () => null)
    await render(<NoteEditor initialContent="" handleRef={handleRef} saveFile={saveFile} />)
    await expect.element(pmRoot).toBeInTheDocument()

    pasteFiles(pmRoot.element(), [new File([], 'q3.pdf', { type: 'application/pdf' })])

    await vi.waitFor(() => {
      expect(saveFile).toHaveBeenCalled()
    })
    expect(handleRef.current?.getMarkdown()).toBe('\n')
  })
})

describe('resource URL paste', () => {
  it('observes a standalone URL while keeping the normal editor insertion', async () => {
    const onUrlPaste = vi.fn()
    const handleRef = createRef<NoteEditorHandle>()
    await render(<NoteEditor initialContent="" onUrlPaste={onUrlPaste} handleRef={handleRef} />)
    await pmRoot.click()
    const clipboard = new DataTransfer()
    clipboard.setData('text/plain', 'https://example.com/page')
    pmRoot
      .element()
      .dispatchEvent(
        new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: clipboard }),
      )
    await vi.waitFor(() => expect(onUrlPaste).toHaveBeenCalledWith('https://example.com/page'))
    expect(handleRef.current?.getMarkdown()).toContain('https://example.com/page')
    clipboard.setData('text/plain', 'Read https://example.com/other for details')
    pmRoot
      .element()
      .dispatchEvent(
        new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: clipboard }),
      )
    expect(onUrlPaste).toHaveBeenCalledTimes(1)
  })
})

describe('latest callback props', () => {
  it('routes a commit-time edit through the callbacks of the render that caused it', async () => {
    const handleRef = createRef<NoteEditorHandle>()
    const previousNoteOnChange = vi.fn()
    const currentNoteOnChange = vi.fn()

    // Stands in for anything mounted inside meowdown's context that dispatches
    // from its own layout effect. Those run child-first, so the edit lands
    // before NoteEditor's own commit-phase work for the same render.
    function EditOnCommit({ armed }: { armed: boolean }): ReactElement | null {
      useLayoutEffect(() => {
        if (armed) handleRef.current?.insertMarkdown('edited')
      }, [armed])
      return null
    }

    const editor = await render(
      <NoteEditor initialContent="" handleRef={handleRef} onChange={previousNoteOnChange}>
        <EditOnCommit armed={false} />
      </NoteEditor>,
    )
    await expect.element(pmRoot).toBeInTheDocument()

    // One render swaps the handler and edits the document — the shape a note
    // switch produces.
    await editor.rerender(
      <NoteEditor initialContent="" handleRef={handleRef} onChange={currentNoteOnChange}>
        <EditOnCommit armed />
      </NoteEditor>,
    )

    await vi.waitFor(() => {
      expect(currentNoteOnChange).toHaveBeenCalled()
    })
    expect(previousNoteOnChange).not.toHaveBeenCalled()
  })
})

describe('NoteEditor revealHeading', () => {
  it('scrolls an unfocused editor to a linked heading', async () => {
    const filler = Array.from({ length: 80 }, (_, index) => `Line ${index}`).join('\n\n')
    const handle = createRef<NoteEditorHandle>()
    const view = await render(
      <div style={{ height: '300px', overflow: 'auto' }} data-testid="scroller">
        <NoteEditor
          initialContent={`# Title\n\n${filler}\n\n## Next steps\n\nBody\n\n${filler}`}
          handleRef={handle}
        />
      </div>,
    )
    const scroller = view.getByTestId('scroller').element()

    expect(handle.current?.revealHeading?.('Missing')).toBe(false)
    expect(handle.current?.revealHeading?.('next-steps')).toBe(true)
    await vi.waitFor(() => expect(scroller.scrollTop).toBeGreaterThan(500))
  })
})
