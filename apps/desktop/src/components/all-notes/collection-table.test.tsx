import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import type { CollectionEntry, TagType } from '@kore/core'
import type { ListSelection } from '@/lib/selection/use-list-selection'
import { columnAggregate, CollectionTable } from './collection-table'

vi.mock('@/providers/settings-provider', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/providers/settings-provider')>()),
  useSettings: () => ({
    settings: { uiDensity: 'default', dateFormat: 'mdy', timeFormat: '12h' },
    updateSettings: vi.fn(),
  }),
}))
const commitProperty = vi.hoisted(() => vi.fn())
vi.mock('@/lib/tags/use-commit-note-property', () => ({
  useCommitNoteProperty: () => commitProperty,
}))
const openRelation = vi.hoisted(() => vi.fn())
vi.mock('@/lib/tags/use-open-relation', () => ({
  useOpenRelation: () => openRelation,
}))
const taskCounts = vi.hoisted(() => ({ current: {} as Record<string, number> }))
vi.mock('@/hooks/use-open-task-counts', () => ({
  useOpenTaskCounts: () => taskCounts.current,
}))

const clickSelect = vi.fn()

function selection(selectedPaths: readonly string[] = []): ListSelection {
  const selected = new Set(selectedPaths)
  return {
    selected,
    selectedCount: selected.size,
    isSelected: (key) => selected.has(key),
    isSoleSelected: (key) => selected.size === 1 && selected.has(key),
    clickSelect,
    select: vi.fn(),
    selectAll: vi.fn(),
    clear: vi.fn(),
    move: vi.fn(),
    extend: vi.fn(),
    activeKey: () => null,
  }
}

const BOOK_TYPE: TagType = {
  properties: [
    { name: 'Author', key: 'author', type: 'text' },
    { name: 'Rating', key: 'rating', type: 'number' },
    { name: 'Read', key: 'read', type: 'checkbox' },
  ],
}

const ENTRIES: CollectionEntry[] = [
  {
    path: 'notes/dispossessed.md',
    title: 'The Dispossessed',
    mtime: new Date(2020, 0, 15).getTime(),
    isPinned: false,
    properties: {
      author: { value: 'Le Guin', valueType: 'string', valueNumber: null },
      rating: { value: '4.5', valueType: 'number', valueNumber: 4.5 },
      read: { value: 'true', valueType: 'boolean', valueNumber: null },
    },
  },
  {
    path: 'notes/dune.md',
    title: 'Dune',
    mtime: new Date(2020, 0, 10).getTime(),
    isPinned: false,
    // `rating` holds a string under a number column — the mismatch case.
    properties: {
      rating: { value: 'five', valueType: 'string', valueNumber: null },
    },
  },
]

const addProperty = vi.fn(async () => {})
const deleteProperty = vi.fn(async () => {})
const createRow = vi.fn(async () => {})

beforeEach(() => {
  addProperty.mockClear()
  deleteProperty.mockClear()
  createRow.mockClear()
  clickSelect.mockClear()
  commitProperty.mockClear()
  taskCounts.current = {}
})

describe('CollectionTable', () => {
  it('hides tag-schema actions when the host does not provide them', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="reading"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )

    expect(view.getByRole('button', { name: 'Add property' }).elements()).toHaveLength(0)
    await view.getByRole('button', { name: 'Column options for Author' }).click()
    expect(view.getByText('Edit property…').elements()).toHaveLength(0)
    expect(view.getByText('Delete property').elements()).toHaveLength(0)
    await expect.element(view.getByText('Sort ascending')).toBeInTheDocument()
  })

  it('keeps conflicting fields visible but read-only', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="reading"
        type={BOOK_TYPE}
        editableKeys={new Set(['rating', 'read'])}
        rawKeys={new Set(['author'])}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )

    await expect.element(view.getByText('Le Guin')).toBeInTheDocument()
    await expect
      .element(
        view
          .getByTitle('Read-only because notes of this type disagree on this property’s kind')
          .first(),
      )
      .toBeInTheDocument()
  })

  it('renders one column per schema property and the stored values', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )

    await expect.element(view.getByRole('button', { name: 'Sort by Author' })).toBeInTheDocument()
    await expect.element(view.getByText('Le Guin')).toBeInTheDocument()
    await expect.element(view.getByText('4.5', { exact: true })).toBeInTheDocument()
    await expect.element(view.getByLabelText('Checked', { exact: true })).toBeInTheDocument()
    // Dune's missing author renders an empty cell, its unread box unchecked.
    await expect.element(view.getByLabelText('Unchecked', { exact: true })).toBeInTheDocument()
  })

  it('shows an open-task badge on rows that have one, and nothing on the rest', async () => {
    taskCounts.current = { 'notes/dispossessed.md': 3 }
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )

    await expect.element(view.getByTitle('3 open tasks')).toBeInTheDocument()
    // Dune has no open tasks — no zero badge, no badge at all.
    expect(view.getByTitle(/open task/).elements()).toHaveLength(1)
  })

  it('shows a mismatched value raw with the warning tint', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )

    const mismatch = view.getByText('five')
    await expect.element(mismatch).toBeInTheDocument()
    await expect
      .element(mismatch)
      .toHaveAttribute('title', 'Value does not match the property type')
  })

  it('cycles a property sort asc → desc → off', async () => {
    const onSortChange = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={onSortChange}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: /Sort by Rating/ }).click()
    expect(onSortChange).toHaveBeenLastCalledWith([{ key: 'rating', direction: 'asc' }])
    await view.unmount()

    const ascending = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[{ key: 'rating', direction: 'asc' }]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={onSortChange}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await ascending.getByRole('button', { name: /Sort by Rating/ }).click()
    expect(onSortChange).toHaveBeenLastCalledWith([{ key: 'rating', direction: 'desc' }])
    await ascending.unmount()

    const descending = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[{ key: 'rating', direction: 'desc' }]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={onSortChange}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await descending.getByRole('button', { name: /Sort by Rating/ }).click()
    expect(onSortChange).toHaveBeenLastCalledWith([])
  })

  it('opens a note from its subject and an editor from a property cell', async () => {
    const onOpen = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={onOpen}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: 'Dune' }).click()
    expect(onOpen).toHaveBeenCalledWith('notes/dune.md', expect.anything())

    // A property cell click belongs to its editor, not the row selection —
    // rows still select through the gutter indicator and keyboard.
    await view.getByText('Le Guin').click()
    await expect.element(view.getByRole('textbox', { name: 'Author' })).toBeInTheDocument()
    expect(clickSelect).not.toHaveBeenCalled()

    // Editing writes through the shared property commit.
    await view.getByRole('textbox', { name: 'Author' }).fill('U. K. Le Guin')
    await userEvent.keyboard('{Enter}')
    expect(commitProperty).toHaveBeenCalledWith('notes/dispossessed.md', 'author', 'U. K. Le Guin')
  })
})

describe('columnAggregate', () => {
  it('sums number columns and counts filled cells elsewhere', () => {
    const [author, rating] = BOOK_TYPE.properties
    expect(columnAggregate(rating!, ENTRIES)).toBe('Σ 4.5')
    expect(columnAggregate(author!, ENTRIES)).toBe('1 filled')
    expect(columnAggregate(author!, [])).toBe('')
  })
})

describe('CollectionTable — built-in sorts, footer, add property', () => {
  it('sorts by Title and Updated through the sentinel keys', async () => {
    const onSortChange = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={onSortChange}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: 'Sort by Title' }).click()
    expect(onSortChange).toHaveBeenLastCalledWith([{ key: '$title', direction: 'asc' }])
    await view.getByRole('button', { name: 'Sort by Updated' }).click()
    expect(onSortChange).toHaveBeenLastCalledWith([{ key: '$updated', direction: 'asc' }])
  })

  it('renders the aggregate footer and the add-property entry point', async () => {
    const onEditSchema = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={onEditSchema}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await expect.element(view.getByText('2 notes')).toBeInTheDocument()
    await expect.element(view.getByText('Σ 4.5', { exact: true })).toBeInTheDocument()
    // The "+" is a name and a type; "More options" is the door to the dialog.
    await view.getByRole('button', { name: 'Add property' }).click()
    await expect.element(page.getByLabelText('Property name')).toBeInTheDocument()
    await page.getByRole('button', { name: 'More options…' }).click()
    expect(onEditSchema).toHaveBeenCalled()
  })

  it('adds a property from the header with a name and a type', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: 'Add property' }).click()
    await page.getByLabelText('Property name').fill('Genre')
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => addProperty.mock.calls.length).toBe(1)
    expect(addProperty).toHaveBeenCalledWith('Genre', 'text')
  })

  it('sorts, hides, and deletes a property from its column menu', async () => {
    const onSortChange = vi.fn()
    const onHideColumn = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onHideColumn={onHideColumn}
        onCreateRow={createRow}
        groups={null}
        onSortChange={onSortChange}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: 'Column options for Author' }).click()
    await page.getByRole('menuitem', { name: 'Sort descending' }).click()
    expect(onSortChange).toHaveBeenCalledWith([{ key: 'author', direction: 'desc' }])

    await view.getByRole('button', { name: 'Column options for Author' }).click()
    await page.getByRole('menuitem', { name: 'Hide column' }).click()
    expect(onHideColumn).toHaveBeenCalledWith('author')

    await view.getByRole('button', { name: 'Column options for Rating' }).click()
    await page.getByRole('menuitem', { name: 'Delete property' }).click()
    await expect.poll(() => deleteProperty.mock.calls.length).toBe(1)
    expect(deleteProperty).toHaveBeenCalledWith('rating')
  })

  it('births a titled row from the "+ New" line, and Escape abandons it', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByRole('button', { name: 'New row' }).click()
    await view.getByLabelText('New row title').fill('Solaris')
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => createRow.mock.calls.length).toBe(1)
    expect(createRow).toHaveBeenCalledWith('Solaris')
    // Back to the "+ New" line once the row is born.
    await expect.element(view.getByRole('button', { name: 'New row' })).toBeInTheDocument()

    await view.getByRole('button', { name: 'New row' }).click()
    await view.getByLabelText('New row title').fill('Abandoned')
    await userEvent.keyboard('{Escape}')
    await expect.element(view.getByRole('button', { name: 'New row' })).toBeInTheDocument()
    expect(createRow).toHaveBeenCalledTimes(1)
  })

  it('applies manual column widths (including Title) to the grid template', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{ $title: 22, author: 20 }}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    const header = view
      .getByRole('button', { name: 'Sort by Title' })
      .element()
      .closest('[style*="grid-template-columns"]') as HTMLElement
    // Title track includes the 3rem left selection gutter + 22rem content width.
    expect(header.style.gridTemplateColumns).toContain('25rem')
    expect(header.style.gridTemplateColumns).toContain('20rem')
  })

  it('steps between inline table cells on Tab after committing, skipping read-only columns', async () => {
    const typeWithReadOnly: TagType = {
      properties: [
        { name: 'Author', key: 'author', type: 'text' },
        { name: 'Created', key: 'created', type: 'created' },
        { name: 'Rating', key: 'rating', type: 'number' },
      ],
    }
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={typeWithReadOnly}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await view.getByText('Le Guin').click()
    const authorInput = view.getByRole('textbox', { name: 'Author' })
    await authorInput.fill('U. K. Le Guin')
    await userEvent.keyboard('{Tab}')

    expect(commitProperty).toHaveBeenCalledWith('notes/dispossessed.md', 'author', 'U. K. Le Guin')
    await expect.element(view.getByRole('spinbutton', { name: 'Rating' })).toBeInTheDocument()
  })

  it('resets a resized column to its default width on double-click', async () => {
    const onColumnWidthChange = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{ author: 20 }}
        onColumnWidthChange={onColumnWidthChange}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    const handle = view.getByRole('separator', { name: 'Resize Author' })
    await userEvent.dblClick(handle)
    expect(onColumnWidthChange).toHaveBeenCalledWith('author', 11.5)
  })

  it('defaults to no frozen columns and freezes/unfreezes up to any column from its menu', async () => {
    const onFrozenColumnsChange = vi.fn()
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        frozenColumns={0}
        onFrozenColumnsChange={onFrozenColumnsChange}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    const titleHeader = view.getByRole('button', { name: 'Sort by Title' }).element()
      .parentElement as HTMLElement
    expect(titleHeader.style.position).toBe('')

    await view.getByRole('button', { name: 'Column options for Author' }).click()
    await page.getByRole('menuitem', { name: 'Freeze up to column' }).click()
    expect(onFrozenColumnsChange).toHaveBeenCalledWith(2)
    await view.unmount()

    const frozenView = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        frozenColumns={2}
        onFrozenColumnsChange={onFrozenColumnsChange}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={null}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    const authorHeader = frozenView.getByRole('button', { name: 'Sort by Author' }).element()
      .parentElement as HTMLElement
    expect(authorHeader.style.position).toBe('sticky')
    expect(authorHeader.style.left).toBe('20rem')
    expect(authorHeader.className).toContain('collection-sticky-col')

    await frozenView.getByRole('button', { name: 'Column options for Author' }).click()
    await page.getByRole('menuitem', { name: 'Unfreeze columns' }).click()
    expect(onFrozenColumnsChange).toHaveBeenLastCalledWith(0)
  })

  it('renders shelf headers with counts between the grouped rows (Plan 29 V1b)', async () => {
    const view = await render(
      <CollectionTable
        entries={ENTRIES}
        tag="book"
        type={BOOK_TYPE}
        selection={selection()}
        sorts={[]}
        columnWidths={{}}
        onColumnWidthChange={() => {}}
        onEditSchema={() => {}}
        onAddProperty={addProperty}
        onDeleteProperty={deleteProperty}
        onCreateRow={createRow}
        groups={[
          {
            label: 'reading',
            commit: 'reading',
            color: 'bg-emerald-500',
            entries: [ENTRIES[0] as CollectionEntry],
          },
          {
            label: 'No Status',
            commit: null,
            color: null,
            entries: [ENTRIES[1] as CollectionEntry],
          },
        ]}
        onSortChange={() => {}}
        onOpen={() => {}}
        registerScrollToIndex={() => {}}
      />,
    )
    await expect.element(view.getByRole('heading', { name: /reading\s*1/ })).toBeInTheDocument()
    await expect.element(view.getByRole('heading', { name: /No Status\s*1/ })).toBeInTheDocument()
    // The rows themselves still render under their shelves.
    await expect.element(view.getByText('The Dispossessed')).toBeInTheDocument()
    await expect.element(view.getByText('Dune')).toBeInTheDocument()
    // The footer keeps counting the whole set, not the shelves.
    await expect.element(view.getByText('2 notes')).toBeInTheDocument()
  })
})
