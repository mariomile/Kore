import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { DateGrid } from './date-grid'

vi.mock('@/providers/settings-provider', async () => {
  const { DEFAULT_SETTINGS } = await import('@kore/core')
  return { useSettings: () => ({ settings: DEFAULT_SETTINGS }) }
})

it('gives every day a finger’s height, and the picked one a round mark', async () => {
  await render(
    <div style={{ width: 340 }}>
      <DateGrid today="2030-05-08" selected="2030-05-15" onPick={vi.fn()} />
    </div>,
  )
  for (const button of page.getByRole('button').elements()) {
    const { width, height } = button.getBoundingClientRect()
    expect(height, button.ariaLabel ?? '').toBeGreaterThanOrEqual(44)
    expect(width, button.ariaLabel ?? '').toBeGreaterThanOrEqual(44)
  }
  const mark = document.querySelector('[aria-pressed="true"] > span')
  if (mark === null) throw new Error('no picked day')
  const { width, height } = mark.getBoundingClientRect()
  expect(width).toBe(height)
  expect(Number.parseFloat(getComputedStyle(mark).borderRadius)).toBeGreaterThanOrEqual(width / 2)
})
