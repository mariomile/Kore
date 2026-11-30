import { render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import { describe, expect, it, vi } from 'vitest'
import { NoteConflictBanner } from './note-conflict-banner'

async function renderBanner() {
  const onKeepMine = vi.fn()
  const onLoadTheirs = vi.fn()
  const onKeepBoth = vi.fn()
  const view = await render(
    <NoteConflictBanner
      onKeepMine={onKeepMine}
      onLoadTheirs={onLoadTheirs}
      onKeepBoth={onKeepBoth}
    />,
  )
  return { view, onKeepMine, onLoadTheirs, onKeepBoth }
}

describe('NoteConflictBanner', () => {
  it('explains the clash and offers the three resolutions', async () => {
    const { view } = await renderBanner()
    expect(view.getByRole('alert').element().textContent).toContain(
      'The same lines changed on another device. Yours is saved; pick what to keep.',
    )
    await expect.element(view.getByRole('button', { name: 'Keep mine' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Load theirs' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Keep both' })).toBeInTheDocument()
    await view.unmount()
  })

  it('fires onKeepMine when keeping the editor buffer', async () => {
    const { view, onKeepMine, onLoadTheirs } = await renderBanner()
    await userEvent.click(view.getByRole('button', { name: 'Keep mine' }))
    expect(onKeepMine).toHaveBeenCalledOnce()
    expect(onLoadTheirs).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('fires onLoadTheirs when loading the external content', async () => {
    const { view, onKeepMine, onLoadTheirs } = await renderBanner()
    await userEvent.click(view.getByRole('button', { name: 'Load theirs' }))
    expect(onLoadTheirs).toHaveBeenCalledOnce()
    expect(onKeepMine).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('fires onKeepBoth when keeping both versions', async () => {
    const { view, onKeepMine, onLoadTheirs, onKeepBoth } = await renderBanner()
    await userEvent.click(view.getByRole('button', { name: 'Keep both' }))
    expect(onKeepBoth).toHaveBeenCalledOnce()
    expect(onKeepMine).not.toHaveBeenCalled()
    expect(onLoadTheirs).not.toHaveBeenCalled()
    await view.unmount()
  })
})
