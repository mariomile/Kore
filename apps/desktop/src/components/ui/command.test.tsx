import { expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { Command, CommandInput, CommandItem, CommandList } from './command'

it('stands the search field on the edges of the rows under it', async () => {
  await render(
    <Command style={{ width: 280 }}>
      <CommandInput placeholder="Search" />
      <CommandList>
        <CommandItem>First row</CommandItem>
      </CommandList>
    </Command>,
  )
  const row = page.getByRole('option').element().getBoundingClientRect()
  const field = document.querySelector('[data-slot="input-group"]')?.getBoundingClientRect()
  expect(field?.left).toBeCloseTo(row.left, 0)
  expect(field?.right).toBeCloseTo(row.right, 0)
})
