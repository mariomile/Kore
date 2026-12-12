import { render } from 'vitest-browser-react'
import { afterEach, describe, expect, it } from 'vitest'
import { setIndexProgress } from '@/lib/index-progress'
import { publishKeyboardHeight } from '@/mobile/use-keyboard'
import { NoMatches } from './search-message'

afterEach(() => {
  setIndexProgress(null)
  publishKeyboardHeight(0)
})

const FIRST_READ = { done: 1_280, total: 5_166, worked: 1_280, fromEmpty: true }

describe('NoMatches', () => {
  it('says "No matches" once the vault is read', async () => {
    const view = await render(<NoMatches />)
    await expect.element(view.getByText('No matches', { exact: true })).toBeVisible()
  })

  it('says "yet" while the vault is first read, and leaves the count to the status pill', async () => {
    setIndexProgress(FIRST_READ)
    const view = await render(<NoMatches />)
    await expect.element(view.getByText('No matches yet')).toBeVisible()
    expect(view.getByText(/Preparing notes/).query()).toBeNull()
  })

  it('carries the count itself while the keyboard hides the status pill', async () => {
    setIndexProgress(FIRST_READ)
    publishKeyboardHeight(300)
    const view = await render(<NoMatches />)
    await expect.element(view.getByText('No matches yet')).toBeVisible()
    await expect.element(view.getByText('Preparing notes… 1,280 of 5,166')).toBeVisible()
  })
})
