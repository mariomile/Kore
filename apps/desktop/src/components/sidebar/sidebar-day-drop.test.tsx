import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { branchDragOut } from '@/editor/branch-drag-out'
import '@/test-utils/locator'
import { SidebarDayDrop } from './sidebar-day-drop'

vi.mock('@/providers/settings-provider', async () => {
  const { DEFAULT_SETTINGS } = await import('@kore/core')
  return {
    useSettings: () => ({
      settings: { ...DEFAULT_SETTINGS, dateFormat: 'mdy', weekStartDay: 'monday' },
      updateSettings: () => {},
      updateSettingsWith: () => {},
    }),
  }
})

const TODAY = '2026-12-09'

function dragEvent(type: string): DragEvent {
  return new DragEvent(type, {
    bubbles: true,
    cancelable: true,
    dataTransfer: new DataTransfer(),
  })
}

function carry(): ReturnType<typeof vi.fn> {
  const move = vi.fn(() => Promise.resolve(true))
  branchDragOut.set({ move, over: null })
  return move
}

function drop(): void {
  branchDragOut.set(null)
}

describe('SidebarDayDrop', () => {
  afterEach(async () => {
    await cleanup()
  })

  it('stays hidden until a block is carried out of a note', async () => {
    const screen = await render(<SidebarDayDrop today={TODAY} />)
    expect(screen.container.querySelector('[aria-label="Move to a day"]')).toBeNull()

    carry()
    await expect.element(page.getByText('Drop on a day')).toBeVisible()

    drop()
    await expect.element(page.getByText('Drop on a day')).not.toBeInTheDocument()
  })

  it('names the hovered day and moves the block into its daily note on drop', async () => {
    await render(<SidebarDayDrop today={TODAY} />)
    const move = carry()

    const friday = page.getByLabelText('Fri, Dec 11')
    await expect.element(friday).toBeInTheDocument()
    const day = friday.element()
    day.dispatchEvent(dragEvent('dragenter'))
    await expect.element(page.getByText('Move to Fri, Dec 11')).toBeVisible()

    day.dispatchEvent(dragEvent('drop'))
    expect(move).toHaveBeenCalledWith(
      expect.objectContaining({
        target: '2026-12-11',
        path: expect.stringContaining('2026-12-11'),
      }),
    )
    await expect.element(page.getByText('Drop on a day')).toBeVisible()
    drop()
  })

  it('starts on the week that holds today and shows five weeks', async () => {
    await render(<SidebarDayDrop today={TODAY} />)
    carry()
    // Monday-start week holding Wed Dec 9 opens on Mon Dec 7; five weeks end Sun Jan 10.
    await expect.element(page.getByLabelText('Mon, Dec 7')).toBeInTheDocument()
    await expect.element(page.getByLabelText('Sun, Jan 10')).toBeInTheDocument()
    expect(page.getByLabelText('Sun, Dec 6').query()).toBeNull()
    drop()
  })
})
