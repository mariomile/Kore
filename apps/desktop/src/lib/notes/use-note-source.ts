import { useQuery } from '@tanstack/react-query'
import { getNote, type NoteRow } from '@kore/core'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { readExistingNoteSource } from '@/lib/read-existing-note-source'
import { useGraph } from '@/providers/graph-provider'

export interface NoteSource {
  /** The note's index row; undefined while it loads, null when the note is not indexed. */
  readonly row: NoteRow | null | undefined
  /** The note's Markdown, re-read whenever its file changes; undefined while it loads, null when unreadable. */
  readonly source: string | null | undefined
}

/**
 * A note's row and Markdown for surfaces that read a note beside the one
 * being edited (the side peek, the Details panel's latest decision). The read
 * is keyed on the row's mtime, so a save refreshes it, and an open editor's
 * live buffer wins over disk.
 */
export function useNoteSource(path: string): NoteSource {
  const { graph } = useGraph()
  const generation = graph?.generation ?? null
  const { data: row } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'note', path],
    queryFn: async () => (await getNote(path)) ?? null,
    enabled: graph !== null,
  })
  const { data: source } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'note-source', path, row?.mtime ?? 0],
    queryFn: async () =>
      generation === null ? null : await readExistingNoteSource(path, generation),
    enabled: generation !== null,
    retry: false,
  })
  return { row, source }
}
