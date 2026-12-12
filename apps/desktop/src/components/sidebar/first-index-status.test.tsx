import { render } from 'vitest-browser-react'
import { afterEach, describe, expect, it } from 'vitest'
import { setIndexProgress } from '@/lib/index-progress'
import { FirstIndexStatus } from './first-index-status'

afterEach(() => {
  setIndexProgress(null)
})

describe('FirstIndexStatus', () => {
  it('says how far the first read of a vault is, as a line and as a bar', async () => {
    setIndexProgress({ done: 1_280, total: 5_166, worked: 1_280, fromEmpty: true })
    const view = await render(<FirstIndexStatus />)

    const bar = view.getByRole('progressbar', { name: 'Preparing notes… 1,280 of 5,166' })
    await expect.element(bar).toBeVisible()
    await expect.element(bar).toHaveAttribute('aria-valuenow', '1280')
    await expect.element(bar).toHaveAttribute('aria-valuemax', '5166')
  })

  it('stays out of the sidebar while the previous index keeps answering', async () => {
    setIndexProgress({ done: 1_280, total: 5_166, worked: 1_280, fromEmpty: false })
    const view = await render(<FirstIndexStatus />)
    expect(view.getByRole('progressbar').query()).toBeNull()
  })

  it('stays out of the sidebar when no pass is running', async () => {
    const view = await render(<FirstIndexStatus />)
    expect(view.getByRole('progressbar').query()).toBeNull()
  })
})
