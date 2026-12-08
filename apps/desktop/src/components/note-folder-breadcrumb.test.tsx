import { render } from 'vitest-browser-react'
import { describe, expect, it } from 'vitest'
import { NoteFolderBreadcrumb } from '@/components/note-folder-breadcrumb'
import { FolderPathTitle } from '@/components/folder-path-title'
import { RouterProvider } from '@/routing/router'

describe('NoteFolderBreadcrumb', () => {
  it('separates folders with a quiet slash and ends without one', async () => {
    const view = await render(
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <NoteFolderBreadcrumb path="Input/Readwise/Articles/Note.md" />
      </RouterProvider>,
    )
    const nav = view.getByRole('navigation', { name: 'Folder' }).element()
    expect(nav.textContent).toBe('Input/Readwise/Articles')
    expect(nav.querySelector('svg')).toBeNull()
  })

  it('keeps only the nearest folders when asked (the iPhone bar)', async () => {
    const view = await render(
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <NoteFolderBreadcrumb path="Input/Readwise/Articles/Note.md" nearest={2} />
      </RouterProvider>,
    )
    const nav = view.getByRole('navigation', { name: 'Folder' }).element()
    expect(nav.textContent).toBe('Readwise/Articles')
  })
})

describe('FolderPathTitle', () => {
  it('reads as one line with the folder as heading and no glyph', async () => {
    const view = await render(
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <FolderPathTitle folder="Input/Readwise/Articles" />
      </RouterProvider>,
    )
    await expect.element(view.getByRole('heading', { name: 'Articles' })).toBeVisible()
    await expect.element(view.getByRole('button', { name: 'Input' })).toBeVisible()
    expect(view.container.querySelector('svg')).toBeNull()
  })

  it('keeps only the nearest parent when asked (the iPhone bar)', async () => {
    const view = await render(
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <FolderPathTitle folder="Input/Readwise/Articles" nearest={1} />
      </RouterProvider>,
    )
    await expect.element(view.getByRole('button', { name: 'Readwise' })).toBeVisible()
    expect(view.container.textContent).not.toContain('Input')
  })
})
