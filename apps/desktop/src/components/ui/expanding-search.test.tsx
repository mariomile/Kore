import { useState, type ReactElement } from 'react'
import { render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import { describe, expect, it } from 'vitest'
import { ExpandingSearch } from './expanding-search'

function Harness({ initial = '' }: { initial?: string }): ReactElement {
  const [value, setValue] = useState(initial)
  return (
    <ExpandingSearch
      value={value}
      onChange={setValue}
      label="Search tasks"
      placeholder="Search or #tag…"
    />
  )
}

describe('ExpandingSearch', () => {
  it('is a round icon until clicked, then a focused field', async () => {
    const view = await render(<Harness />)

    await view.getByRole('button', { name: 'Search tasks' }).click()

    const field = view.getByRole('textbox', { name: 'Search tasks' })
    await expect.element(field).toHaveFocus()
    await userEvent.keyboard('home')
    await expect.element(field).toHaveValue('home')
  })

  it('stays open while it holds a query and folds back once emptied and left', async () => {
    const view = await render(<Harness initial="#work" />)

    const field = view.getByRole('textbox', { name: 'Search tasks' })
    await expect.element(field).toHaveValue('#work')

    await field.clear()
    field.element().blur()
    await expect.element(view.getByRole('button', { name: 'Search tasks' })).toBeVisible()
  })

  it('clears and folds on Escape', async () => {
    const view = await render(<Harness />)

    await view.getByRole('button', { name: 'Search tasks' }).click()
    await userEvent.keyboard('home{Escape}')

    await expect.element(view.getByRole('button', { name: 'Search tasks' })).toBeVisible()
  })
})
