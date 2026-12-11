import { useMemo, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { listNotes } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { allNotesQueryKey } from '@/lib/notes/all-notes-query'
import { useGraph } from '@/providers/graph-provider'
import { AgentsSection } from './agents-section'
import { NotePeek } from './note-peek'
import { FolderRailHeader } from './rail-header'
import { RecentNotesSection } from './recent-notes-section'

const WEEK_MS = 7 * 24 * 60 * 60 * 1000

/**
 * A folder page's Details: the folder named with how many notes it holds and
 * how many changed this week, the row the table points at read in place, its
 * latest notes, and the agents that worked in it. The list covers every
 * subfolder, and shares the folder page's query key when the page includes
 * subfolders too.
 */
export function FolderContextSidebar({
  folder,
  peekPath,
}: {
  folder: string
  peekPath: string | null
}): ReactElement {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  // Always the whole subtree: a folder that only holds subfolders (CRM with
  // People and Companies) still has notes worth summing up.
  const scope = useMemo(() => ({ path: folder, recursive: true }), [folder])
  const { data: notes, dataUpdatedAt } = useQuery({
    queryKey: allNotesQueryKey(graph?.root, null, scope),
    queryFn: () => listNotes({ tag: null, folder: scope }),
    enabled: bridgeReady && graph !== null,
  })
  const subtitle = useMemo(() => {
    if (notes === undefined) {
      return null
    }
    // The fetch time, not render time, keeps the count pure across re-renders.
    const since = dataUpdatedAt - WEEK_MS
    const recent = notes.filter((note) => note.mtime >= since).length
    const count = `${notes.length} ${notes.length === 1 ? 'note' : 'notes'}`
    return recent === 0 ? count : `${count} · ${recent} edited this week`
  }, [notes, dataUpdatedAt])

  return (
    <>
      <FolderRailHeader path={folder} subtitle={subtitle} />
      <div className="mt-2 flex flex-col gap-4 pb-4">
        {peekPath === null ? null : <NotePeek path={peekPath} />}
        <div className="flex flex-col gap-4 px-2">
          <RecentNotesSection notes={notes ?? []} />
          <AgentsSection scope={{ kind: 'folder', path: folder }} />
        </div>
      </div>
    </>
  )
}
