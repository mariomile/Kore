import type { CaretSelection } from '@/editor/arrival-caret'
import { isMobileSurface } from '@/lib/platform-surface'
import { onNoteMoved, withMovedPath } from '@/lib/note-moves'
import { normalizeRoute, routesEqual, type Route } from './route'

/**
 * The router's state as a plain external store (Plan 06 history semantics,
 * lifted out of React so one store can back several `RouterProvider`
 * bindings: a pane's own subtree and the workspace chrome bound to the
 * active pane). Behaviour is unchanged from the previous provider: `navigate`
 * pushes and truncates forward entries, `back`/`forward` move the cursor,
 * history entries carry scroll offsets and the caret a note page left there,
 * long-lived surfaces remember where they were left, and a note move rewrites
 * every entry and surface pointing at the old path.
 * Note-move following is not wired up at construction: call `connect()` from
 * a `useEffect` so it survives a StrictMode mount→cleanup→re-mount without
 * ending up unsubscribed or double-subscribed.
 */

export interface NavigateOptions {
  /**
   * Seed the new entry with where the target surface was left: its scroll
   * offset and, for a note, its caret.
   */
  restoreSurface?: boolean
  /** Ask the destination to focus its primary input on arrival. */
  focusEditor?: boolean
}

/**
 * Where a note page's caret was when it left a history entry, in the editor's
 * JSON selection form, with the note it belongs to.
 */
export interface SavedCaret {
  readonly path: string
  readonly selection: CaretSelection
}

export interface RouterSnapshot {
  readonly route: Route
  readonly entryId: number
  readonly arrivalSeq: number
  readonly arrivalFocusEditor: boolean
  readonly canBack: boolean
  readonly canForward: boolean
  readonly backRoute: Route | null
  /** Every route of the history, oldest first (the trail ⌘[ walks). */
  readonly history: readonly Route[]
  /** Where the current route sits in {@link history}. */
  readonly historyIndex: number
  /** A view inside the current entry takes the next Back (see `setViewBack`). */
  readonly viewBack: boolean
}

export interface RouterStore {
  subscribe(listener: () => void): () => void
  getSnapshot(): RouterSnapshot
  navigate(route: Route, options?: NavigateOptions): void
  back(): void
  forward(): void
  /** Jump to entry `index` of the history in one move (a trail pick). */
  go(index: number): void
  /**
   * Let a view inside the current entry take the next Back first (a zoomed
   * block steps out before the note is left). `owner` keys the step so each
   * view replaces or clears only its own; `null` clears. While any step is
   * set, `canBack` is true and `back()` runs the latest one instead of moving.
   */
  setViewBack(owner: object, step: (() => void) | null): void
  /** Synchronous, monotonic navigation-state revision. */
  navigationRevision(): number
  saveScrollState(offset: number): void
  clearScrollState(): void
  savedScroll(): number | null
  /**
   * Record the caret a note page left on history entry `entryId`, so Back or
   * Forward returning there puts it back. Keyed by entry, not by the current
   * one: a page saves as it unmounts, after the router has already moved on.
   */
  saveCaret(entryId: number, caret: SavedCaret): void
  /** The caret saved on `entryId` (present when revisited), or `null`. */
  savedCaret(entryId: number): SavedCaret | null
  /**
   * Start following note moves and return the unsubscribe. Idempotent: a
   * second call while already connected returns the same unsubscribe instead
   * of adding a second subscription. Not done at construction time, because a
   * StrictMode mount→cleanup→re-mount around a `connect` effect must leave
   * the store subscribed exactly once, not zero or two times.
   */
  connect(): () => void
  /**
   * Let the owner take over arrivals: `intercept` sees every route this store
   * is about to show (navigate, Back, Forward, a trail pick) and returns true
   * when it handled it elsewhere, which leaves this store where it is. The
   * split panes use it so a page is never shown in two panes at once.
   */
  setIntercept(intercept: ((route: Route) => boolean) | null): void
}

interface HistoryEntry {
  id: number
  route: Route
}

/**
 * Where a surface was left, with a route that shows it: a moved note's
 * memory follows the file through it.
 */
interface SurfaceMemory {
  route: Route
  offset?: number
  caret?: SavedCaret
}

/**
 * What a route shows, when where it was left outlives a history entry: the
 * daily notes, and each note, whose tab comes back where it was left.
 */
function surfaceForRoute(route: Route): string | null {
  switch (route.kind) {
    case 'today':
    case 'daily':
      return 'daily'
    case 'note':
      return `note:${route.path}`
    default:
      return null
  }
}

export function createRouterStore(initialRoute: Route = { kind: 'today' }): RouterStore {
  let stack: HistoryEntry[] = [{ id: 0, route: normalizeRoute(initialRoute) }]
  let index = 0
  let arrivalSeq = 0
  // Desktop open-on-today puts the caret in the daily note; mobile keeps the
  // keyboard down until an explicit capture gesture.
  let arrivalFocusEditor = !isMobileSurface() && stack[0]!.route.kind === 'today'
  let nextId = 1
  let revision = 0
  const scrollById = new Map<number, number>()
  const memoryBySurface = new Map<string, SurfaceMemory>()
  const caretById = new Map<number, SavedCaret>()
  const listeners = new Set<() => void>()
  const viewBacks = new Map<object, () => void>()
  let intercept: ((route: Route) => boolean) | null = null

  function current(): HistoryEntry {
    return stack[index]!
  }

  function rememberSurface(route: Route, left: Omit<SurfaceMemory, 'route'>): void {
    const surface = surfaceForRoute(route)
    if (surface !== null) {
      memoryBySurface.set(surface, { ...memoryBySurface.get(surface), ...left, route })
    }
  }

  function buildSnapshot(): RouterSnapshot {
    const entry = current()
    return {
      route: entry.route,
      entryId: entry.id,
      arrivalSeq,
      arrivalFocusEditor,
      canBack: viewBacks.size > 0 || index > 0,
      canForward: index < stack.length - 1,
      backRoute: index > 0 ? stack[index - 1]!.route : null,
      history: stack.map((entry) => entry.route),
      historyIndex: index,
      viewBack: viewBacks.size > 0,
    }
  }

  let snapshot = buildSnapshot()

  function emit(): void {
    snapshot = buildSnapshot()
    for (const listener of listeners) {
      listener()
    }
  }

  function navigate(route: Route, options?: NavigateOptions): void {
    const target = normalizeRoute(route)
    if (intercept?.(target) === true) {
      return
    }
    revision += 1
    const surface = surfaceForRoute(target)
    // A surface restore only means something when coming from OFF the surface;
    // the Daily tab clicked while already on the stream is an explicit
    // re-anchor request, exactly like ⌘D.
    const returning =
      options?.restoreSurface === true &&
      surface !== null &&
      surfaceForRoute(current().route) !== surface
    const left = returning ? memoryBySurface.get(surface) : undefined
    const restored = left?.offset
    if (surface !== null && left === undefined) {
      // An explicit arrival re-anchors the surface, making what it remembered
      // stale — drop it so a later nav-tab return re-anchors too instead of
      // resurrecting the pre-arrival position. Scrolling after the arrival
      // repopulates it.
      memoryBySurface.delete(surface)
    }
    const entry = current()
    if (routesEqual(entry.route, target)) {
      if (restored !== undefined) {
        scrollById.set(entry.id, restored)
      } else {
        // No stack growth — but this is still an explicit arrival: forget the
        // entry's saved offset so the view re-anchors to its target instead of
        // restoring the old scroll position.
        scrollById.delete(entry.id)
      }
      // Likewise its caret: an explicit arrival starts the page fresh.
      caretById.delete(entry.id)
    } else if (
      entry.route.kind === 'settings' &&
      target.kind === 'settings' &&
      !isMobileSurface()
    ) {
      // On the Mac Settings is one overlay. Switching pages (navigator,
      // palette Agents, the chat chip) replaces the current entry so Close,
      // Escape, ⌘,, and ⌘W leave Settings in one step instead of walking the
      // group stack. The iPhone pushes each page over the list instead.
      stack = stack.map((item, position) =>
        position === index ? { ...item, route: target } : item,
      )
    } else {
      for (const dropped of stack.slice(index + 1)) {
        scrollById.delete(dropped.id) // truncated branch — free its offsets
        caretById.delete(dropped.id)
      }
      const id = nextId++
      // Seed the fresh entry with where the surface was left.
      if (restored !== undefined) {
        scrollById.set(id, restored)
      }
      if (left?.caret !== undefined) {
        caretById.set(id, left.caret)
      }
      stack = [...stack.slice(0, index + 1), { id, route: target }]
      index = stack.length - 1
    }
    arrivalSeq += 1
    arrivalFocusEditor = options?.focusEditor === true
    emit()
  }

  function back(): void {
    const viewStep = [...viewBacks.values()].at(-1)
    if (viewStep !== undefined) {
      viewStep()
      return
    }
    if (index === 0) {
      return // nothing behind us — must not advance the navigation revision
    }
    if (intercept?.(stack[index - 1]!.route) === true) {
      return
    }
    revision += 1
    arrivalFocusEditor = false
    index -= 1
    emit()
  }

  function setViewBack(owner: object, step: (() => void) | null): void {
    const had = viewBacks.has(owner)
    viewBacks.delete(owner)
    if (step !== null) {
      viewBacks.set(owner, step)
    }
    if (had !== (step !== null)) {
      emit()
    }
  }

  function forward(): void {
    go(index + 1)
  }

  function go(target: number): void {
    if (target === index || target < 0 || target >= stack.length) {
      return
    }
    if (intercept?.(stack[target]!.route) === true) {
      return
    }
    revision += 1
    arrivalFocusEditor = false
    index = target
    emit()
  }

  function followNoteMove(from: string, to: string): void {
    if (withMovedPath(current().route, from, to) !== null) {
      revision += 1
    }
    let changed = false
    stack = stack.map((item) => {
      const route = withMovedPath(item.route, from, to)
      if (route === null) {
        return item
      }
      changed = true
      return { ...item, route }
    })
    // A copy to walk: the loop re-keys the map it reads.
    const surfaces = [...memoryBySurface]
    for (const [surface, left] of surfaces) {
      const route = withMovedPath(left.route, from, to)
      if (route !== null) {
        memoryBySurface.delete(surface)
        rememberSurface(route, left)
      }
    }
    if (changed) {
      emit()
    }
  }

  let disconnect: (() => void) | null = null

  function connect(): () => void {
    if (disconnect === null) {
      const unsubscribe = onNoteMoved(followNoteMove)
      disconnect = () => {
        unsubscribe()
        disconnect = null
      }
    }
    return disconnect
  }

  return {
    subscribe(listener) {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
    getSnapshot: () => snapshot,
    setIntercept(next) {
      intercept = next
    },
    navigate,
    back,
    forward,
    go,
    setViewBack,
    navigationRevision: () => revision,
    saveScrollState(offset) {
      const { id, route } = current()
      scrollById.set(id, offset)
      rememberSurface(route, { offset })
    },
    clearScrollState() {
      scrollById.delete(current().id)
      const surface = surfaceForRoute(current().route)
      if (surface !== null) {
        memoryBySurface.delete(surface)
      }
    },
    savedScroll: () => scrollById.get(current().id) ?? null,
    saveCaret(entryId, caret) {
      if (stack.some((entry) => entry.id === entryId)) {
        caretById.set(entryId, caret)
      }
      // The note's tab brings it back too, whatever became of the entry.
      rememberSurface({ kind: 'note', path: caret.path }, { caret })
    },
    savedCaret: (entryId) => caretById.get(entryId) ?? null,
    connect,
  }
}
