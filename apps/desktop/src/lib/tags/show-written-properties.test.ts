import { afterEach, describe, expect, it } from 'vitest'
import type { CollectionEntry, CollectionValue } from '@kore/core'
import { INDEX_QUERY_SCOPE, queryClient } from '@/lib/query-client'
import { showWrittenProperties } from './show-written-properties'

const ROOT = '/vault'
function text(value: string): CollectionValue {
  return { value, valueType: 'string', valueNumber: null }
}

function row(path: string, properties: Record<string, CollectionValue>): CollectionEntry {
  return { path, title: path, mtime: 0, isPinned: false, properties }
}

afterEach(() => queryClient.clear())

describe('showWrittenProperties', () => {
  it('shows a picked value in every cached view of the note before the re-index', async () => {
    const collectionKey = [INDEX_QUERY_SCOPE, ROOT, 'collection', 'project', '', 'all']
    const other = row('b.md', { status: text('active') })
    queryClient.setQueryData(collectionKey, [row('a.md', { status: text('active') }), other])
    const reusableKey = [INDEX_QUERY_SCOPE, ROOT, 'reusable-collection', 'Projects', '']
    queryClient.setQueryData(reusableKey, { status: 'resolved', rows: [row('a.md', {})] })
    const fieldsKey = [INDEX_QUERY_SCOPE, ROOT, 'note-properties', 'a.md']
    queryClient.setQueryData(fieldsKey, { status: text('active') })

    await showWrittenProperties(ROOT, 'a.md', { priority: 'High' })

    const rows = queryClient.getQueryData<CollectionEntry[]>(collectionKey)
    expect(rows?.[0]?.properties['priority']).toEqual(text('High'))
    expect(rows?.[1]).toBe(other)
    expect(
      queryClient.getQueryData<{ rows: CollectionEntry[] }>(reusableKey)?.rows[0]?.properties,
    ).toEqual({ priority: text('High') })
    expect(queryClient.getQueryData(fieldsKey)).toEqual({
      status: text('active'),
      priority: text('High'),
    })
  })

  it('leaves another vault and unloaded queries alone', async () => {
    const elsewhere = [INDEX_QUERY_SCOPE, '/other', 'collection', 'project', '', 'all']
    const rows = [row('a.md', {})]
    queryClient.setQueryData(elsewhere, rows)

    await showWrittenProperties(ROOT, 'a.md', { priority: 'High' })

    expect(queryClient.getQueryData(elsewhere)).toBe(rows)
    expect(queryClient.getQueryData([INDEX_QUERY_SCOPE, ROOT, 'note-properties', 'a.md'])).toBe(
      undefined,
    )
  })
})
