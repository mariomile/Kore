import { describe, expect, it } from 'vitest'
import { emitNoteMoved } from '@/lib/note-moves'
import { createRouterStore } from './router-store'

describe('createRouterStore', () => {
  it('navigates, truncates forward history, and notifies subscribers', () => {
    const store = createRouterStore()
    let notified = 0
    store.subscribe(() => {
      notified += 1
    })
    store.navigate({ kind: 'daily', date: '2026-06-08' })
    store.navigate({ kind: 'note', path: 'notes/a.md' })
    store.back()
    expect(store.getSnapshot().route).toEqual({ kind: 'daily', date: '2026-06-08' })
    expect(store.getSnapshot().canForward).toBe(true)
    store.navigate({ kind: 'search', query: 'x' })
    expect(store.getSnapshot().canForward).toBe(false)
    expect(notified).toBe(4)
  })

  it('lets a view take Back first, then moves through history', () => {
    const store = createRouterStore()
    store.navigate({ kind: 'note', path: 'notes/a.md' })
    const owner = {}
    let stepped = 0
    store.setViewBack(owner, () => {
      stepped += 1
      store.setViewBack(owner, null)
    })
    expect(store.getSnapshot().canBack).toBe(true)
    const revision = store.navigationRevision()
    store.back()
    expect(stepped).toBe(1)
    expect(store.getSnapshot().route).toEqual({ kind: 'note', path: 'notes/a.md' })
    expect(store.navigationRevision()).toBe(revision)
    store.back()
    expect(store.getSnapshot().route).toEqual({ kind: 'today' })
    // A view step alone makes Back available at the bottom of the stack.
    store.setViewBack(owner, () => undefined)
    expect(store.getSnapshot().canBack).toBe(true)
    store.setViewBack(owner, null)
    expect(store.getSnapshot().canBack).toBe(false)
  })

  it('exposes the history and jumps several entries in one move', () => {
    const store = createRouterStore()
    store.navigate({ kind: 'note', path: 'notes/a.md' })
    store.navigate({ kind: 'note', path: 'notes/b.md' })
    store.navigate({ kind: 'tasks' })
    expect(store.getSnapshot().history).toHaveLength(4)
    expect(store.getSnapshot().historyIndex).toBe(3)
    const revision = store.navigationRevision()
    store.go(1)
    expect(store.getSnapshot().route).toEqual({ kind: 'note', path: 'notes/a.md' })
    expect(store.getSnapshot().historyIndex).toBe(1)
    expect(store.getSnapshot().canForward).toBe(true)
    expect(store.navigationRevision()).toBe(revision + 1)
    store.go(1)
    store.go(9)
    expect(store.navigationRevision()).toBe(revision + 1)
  })

  it('returns the same snapshot object until something changes', () => {
    const store = createRouterStore()
    const before = store.getSnapshot()
    store.back() // at the bottom of the stack: a true no-op
    expect(store.getSnapshot()).toBe(before)
    expect(store.navigationRevision()).toBe(0)
  })

  it('follows note moves only while connected', () => {
    const store = createRouterStore({ kind: 'note', path: 'notes/a.md' })
    const revisionBeforeConnect = store.navigationRevision()
    const disconnect = store.connect()
    emitNoteMoved('notes/a.md', 'notes/b.md')
    expect(store.getSnapshot().route).toEqual({ kind: 'note', path: 'notes/b.md' })
    expect(store.navigationRevision()).toBeGreaterThan(revisionBeforeConnect)
    disconnect()
    emitNoteMoved('notes/b.md', 'notes/c.md')
    expect(store.getSnapshot().route).toEqual({ kind: 'note', path: 'notes/b.md' })
  })

  it('follows a moved folder for every route that shows one of its files', () => {
    const store = createRouterStore({ kind: 'base', path: 'Work/plan.base', view: null })
    store.navigate({ kind: 'canvas', path: 'Work/map.canvas' })
    store.navigate({ kind: 'note', path: 'Workshop/a.md' })
    const disconnect = store.connect()
    emitNoteMoved('Work', 'Archive/Work')
    expect(store.getSnapshot().route).toEqual({ kind: 'note', path: 'Workshop/a.md' })
    store.back()
    expect(store.getSnapshot().route).toEqual({ kind: 'canvas', path: 'Archive/Work/map.canvas' })
    store.back()
    expect(store.getSnapshot().route).toEqual({
      kind: 'base',
      path: 'Archive/Work/plan.base',
      view: null,
    })
    disconnect()
  })

  it('keeps a note page caret per entry until an explicit arrival or truncation', () => {
    const store = createRouterStore({ kind: 'note', path: 'a.md' })
    const caret = { path: 'a.md', selection: { type: 'text', anchor: 4, head: 4 } }
    const first = store.getSnapshot().entryId
    store.navigate({ kind: 'note', path: 'b.md' })
    store.saveCaret(first, caret)
    store.back()
    expect(store.savedCaret(first)).toEqual(caret)
    // Re-navigating to the note on screen is a fresh arrival.
    store.navigate({ kind: 'note', path: 'a.md' })
    expect(store.savedCaret(first)).toBeNull()

    store.navigate({ kind: 'note', path: 'b.md' })
    const second = store.getSnapshot().entryId
    store.saveCaret(second, { path: 'b.md', selection: caret.selection })
    store.back()
    store.navigate({ kind: 'search', query: 'x' }) // truncates b.md's entry
    expect(store.savedCaret(second)).toBeNull()
    // A late save onto a dropped entry is ignored.
    store.saveCaret(second, { path: 'b.md', selection: caret.selection })
    expect(store.savedCaret(second)).toBeNull()
  })

  it("brings a note's caret back with its tab, whatever became of its entry", () => {
    const store = createRouterStore()
    const caret = { path: 'a.md', selection: { type: 'text', anchor: 4, head: 4 } }
    store.navigate({ kind: 'note', path: 'a.md' })
    const left = store.getSnapshot().entryId
    store.back()
    store.navigate({ kind: 'search', query: 'x' }) // truncates a.md's entry
    store.saveCaret(left, caret) // its page goes away later, as it leaves the warm set

    store.navigate({ kind: 'note', path: 'a.md' }, { restoreSurface: true })
    expect(store.savedCaret(store.getSnapshot().entryId)).toEqual(caret)

    // Arriving any other way starts the note fresh, and its tab stays fresh.
    store.navigate({ kind: 'search', query: 'x' })
    store.navigate({ kind: 'note', path: 'a.md' })
    expect(store.savedCaret(store.getSnapshot().entryId)).toBeNull()
    store.navigate({ kind: 'search', query: 'x' })
    store.navigate({ kind: 'note', path: 'a.md' }, { restoreSurface: true })
    expect(store.savedCaret(store.getSnapshot().entryId)).toBeNull()
  })
})
