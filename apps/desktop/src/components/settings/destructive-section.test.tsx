import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { DestructiveSection } from './destructive-section'

const root = `/Users/someone/${'averylongfoldernamewithoutspaces'.repeat(4)}/Notes`

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root, name: 'Notes' }, forget: vi.fn(), deleteGraph: vi.fn() }),
}))

it('wraps a long vault path inside the dialog', async () => {
  await render(<DestructiveSection />)
  await page
    .getByRole('button', { name: /forget/i })
    .first()
    .click()
  const dialog = page.getByRole('dialog')
  await expect.element(dialog).toBeVisible()
  const path = dialog.getByText(root).element().getBoundingClientRect()
  const box = dialog.element().getBoundingClientRect()
  expect(path.right).toBeLessThanOrEqual(box.right)
  expect(path.left).toBeGreaterThanOrEqual(box.left)
})
