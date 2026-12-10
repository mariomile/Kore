import { render } from 'vitest-browser-react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { TooltipProvider } from '@/components/ui/tooltip'
import { ContextCollapsedRail } from './context-collapsed-rail'

const toggleContextSidebar = vi.hoisted(() => vi.fn())

vi.mock('@/providers/sidebar-provider', () => ({
  useSidebar: () => ({ toggleContextSidebar }),
}))

beforeEach(() => {
  toggleContextSidebar.mockClear()
})

describe('ContextCollapsedRail', () => {
  it('holds only the toggle that brings the details back', async () => {
    const view = await render(
      <div className="h-[560px] w-11">
        <TooltipProvider>
          <ContextCollapsedRail />
        </TooltipProvider>
      </div>,
    )

    expect(view.getByRole('button').all()).toHaveLength(1)
    await view.getByRole('button', { name: 'Toggle context panel' }).click()
    expect(toggleContextSidebar).toHaveBeenCalledTimes(1)
  })
})
