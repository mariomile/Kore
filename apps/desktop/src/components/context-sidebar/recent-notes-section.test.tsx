import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'

const navigateNoteLink = vi.hoisted(() => vi.fn())
vi.mock('@/hooks/use-note-link-navigation', () => ({
  useNoteLinkNavigation: () => navigateNoteLink,
}))
vi.mock('@/providers/settings-provider', () => ({ useSettings: () => ({ settings: {} }) }))
vi.mock('@/lib/dates', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/dates')>()),
  formatRecencyLabel: (ms: number) => `t${ms}`,
}))
vi.mock('@/components/link-peek', () => ({
  LinkPeek: ({ request }: { request: { target: string } }) => <p>peek {request.target}</p>,
}))

const { RecentNotesSection } = await import('./recent-notes-section')

function note(path: string, mtime: number) {
  return { path, title: path.replace(/\.md$/, ''), mtime } as never
}

describe('RecentNotesSection', () => {
  it('lists the five newest notes first and peeks one on click', async () => {
    const notes = [1, 7, 3, 9, 5, 2].map((n) => note(`n${n}.md`, n))
    const view = await render(<RecentNotesSection notes={notes} />)

    const rows = view.getByRole('listitem')
    expect(rows.elements().map((row) => row.textContent)).toEqual([
      'n9t9',
      'n7t7',
      'n5t5',
      'n3t3',
      'n2t2',
    ])
    await view.getByRole('button', { name: /n9/ }).click()
    await expect.element(view.getByText('peek n9')).toBeInTheDocument()
  })

  it('renders nothing for an empty folder', async () => {
    const view = await render(<RecentNotesSection notes={[]} />)
    expect(view.container.textContent).toBe('')
  })
})
