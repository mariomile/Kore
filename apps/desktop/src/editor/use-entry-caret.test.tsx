import { describe, expect, it } from 'vitest'
import { render } from 'vitest-browser-react'
import { useLayoutEffect, type ReactElement } from 'react'
import { RouterProvider, useRouter } from '@/routing/router'
import { createRouterStore } from '@/routing/router-store'
import type { CaretSelection } from './arrival-caret'
import type { NoteEditorHandle } from './note-editor'
import { useEntryCaret } from './use-entry-caret'

const caretAt = (anchor: number): CaretSelection => ({ type: 'text', anchor, head: anchor })

/**
 * A note page as the note route mounts it — one per entry, keyed by path —
 * reduced to its caret memory: it records what it found on arrival and saves
 * `leaveAt` as it unmounts, the way NotePane does when its editor goes.
 */
function Pages({
  enabled,
  leaveAt,
  arrivals,
}: {
  enabled: boolean
  leaveAt: number
  arrivals: Array<[string, CaretSelection | null]>
}): ReactElement | null {
  const { route } = useRouter()
  return route.kind === 'note' ? (
    <Page
      key={route.path}
      path={route.path}
      enabled={enabled}
      leaveAt={leaveAt}
      arrivals={arrivals}
    />
  ) : null
}

function Page({
  path,
  enabled,
  leaveAt,
  arrivals,
}: {
  path: string
  enabled: boolean
  leaveAt: number
  arrivals: Array<[string, CaretSelection | null]>
}): null {
  const caret = useEntryCaret(enabled)
  useLayoutEffect(() => {
    arrivals.push([path, caret.saved(path)])
    const handle = { getSelection: () => caretAt(leaveAt) } as NoteEditorHandle
    return () => caret.save(path, handle)
  }, [arrivals, caret, path, leaveAt])
  return null
}

async function walk(enabled: boolean): Promise<Array<[string, CaretSelection | null]>> {
  const store = createRouterStore({ kind: 'note', path: 'a.md' })
  const arrivals: Array<[string, CaretSelection | null]> = []
  await render(
    <RouterProvider store={store}>
      <Pages enabled={enabled} leaveAt={7} arrivals={arrivals} />
    </RouterProvider>,
  )
  store.navigate({ kind: 'note', path: 'b.md' })
  await new Promise((resolve) => setTimeout(resolve, 0))
  store.back()
  await new Promise((resolve) => setTimeout(resolve, 0))
  return arrivals
}

describe('useEntryCaret', () => {
  it('gives a page its caret back when Back returns to its entry', async () => {
    const arrivals = await walk(true)
    expect(arrivals).toEqual([
      ['a.md', null],
      ['b.md', null],
      ['a.md', caretAt(7)],
    ])
  })

  it('remembers nothing when disabled', async () => {
    const arrivals = await walk(false)
    expect(arrivals.map(([, caret]) => caret)).toEqual([null, null, null])
  })
})
