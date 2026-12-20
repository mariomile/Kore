/**
 * The free tiling of a split tab (Mario, 2026-12-17: every pane splits right
 * or below, nested as deep as you like). A tree whose leaves are panes and
 * whose inner nodes lay their children side by side (`row`) or stacked
 * (`column`), each child taking its share of `sizes` (fractions summing to 1).
 *
 * Every operation is pure and returns the input object itself when nothing
 * changed, so callers can skip no-op writes by identity.
 */

export type PaneAxis = 'row' | 'column'

/** Where a new pane lands next to an existing one. */
export type PaneSide = 'left' | 'right' | 'top' | 'bottom'

export type PaneDirection = 'left' | 'right' | 'up' | 'down'

/** The direction that leads from a pane to whatever sits on `side` of it. */
export function directionToward(side: PaneSide): PaneDirection {
  return side === 'top' ? 'up' : side === 'bottom' ? 'down' : side
}

/** One pane. `page` is what it shows; null is the launcher of a new pane. */
export interface PaneLeaf<Page> {
  readonly kind: 'pane'
  readonly id: string
  readonly page: Page | null
}

/** Two or more panes or splits laid out along `axis`. */
export interface PaneSplit<Page> {
  readonly kind: 'split'
  readonly id: string
  readonly axis: PaneAxis
  readonly children: readonly PaneTree<Page>[]
  /** One fraction per child, summing to 1. */
  readonly sizes: readonly number[]
}

export type PaneTree<Page> = PaneLeaf<Page> | PaneSplit<Page>

/** A pane's box in the unit square the whole tree fills. */
export interface PaneRect {
  readonly x: number
  readonly y: number
  readonly width: number
  readonly height: number
}

function axisOf(side: PaneSide): PaneAxis {
  return side === 'left' || side === 'right' ? 'row' : 'column'
}

function before(side: PaneSide): boolean {
  return side === 'left' || side === 'top'
}

/** Scale `sizes` so they sum to 1; equal shares when they cannot be used. */
export function normalizeSizes(sizes: readonly number[]): number[] {
  const total = sizes.reduce((sum, size) => sum + (Number.isFinite(size) && size > 0 ? size : 0), 0)
  if (total <= 0) {
    return sizes.map(() => 1 / sizes.length)
  }
  return sizes.map((size) => (Number.isFinite(size) && size > 0 ? size : 0) / total)
}

/** Every pane, in reading order (left to right, top to bottom). */
export function paneLeaves<Page>(tree: PaneTree<Page>): PaneLeaf<Page>[] {
  return tree.kind === 'pane' ? [tree] : tree.children.flatMap((child) => paneLeaves(child))
}

export function findPaneLeaf<Page>(tree: PaneTree<Page>, id: string): PaneLeaf<Page> | null {
  return paneLeaves(tree).find((leaf) => leaf.id === id) ?? null
}

/** Rewrite every pane through `update`; unchanged panes keep their identity. */
export function mapPaneLeaves<Page>(
  tree: PaneTree<Page>,
  update: (leaf: PaneLeaf<Page>) => PaneLeaf<Page>,
): PaneTree<Page> {
  if (tree.kind === 'pane') {
    return update(tree)
  }
  const children = tree.children.map((child) => mapPaneLeaves(child, update))
  return children.every((child, index) => child === tree.children[index])
    ? tree
    : { ...tree, children }
}

/** Set one pane's page. */
export function setPanePage<Page>(
  tree: PaneTree<Page>,
  id: string,
  page: Page | null,
): PaneTree<Page> {
  return mapPaneLeaves(tree, (leaf) =>
    leaf.id === id && leaf.page !== page ? { ...leaf, page } : leaf,
  )
}

/**
 * Put `leaf` on `side` of the node `targetId`: a pane, or a whole split (the
 * tree's root id puts it along the window's edge, like a chat full width
 * under two notes). When the target already sits in a split along the same
 * axis the new pane joins it and halves the target's share; otherwise the
 * target becomes a split of two equal halves, named `splitId`. An unknown
 * target leaves the tree unchanged.
 */
export function splitPaneLeaf<Page>(
  tree: PaneTree<Page>,
  targetId: string,
  side: PaneSide,
  leaf: PaneLeaf<Page>,
  splitId: string,
): PaneTree<Page> {
  const axis = axisOf(side)
  if (tree.id === targetId) {
    if (tree.kind === 'split' && tree.axis === axis) {
      const children = before(side) ? [leaf, ...tree.children] : [...tree.children, leaf]
      const share = 1 / children.length
      const sizes = before(side)
        ? [share, ...tree.sizes.map((size) => size * (1 - share))]
        : [...tree.sizes.map((size) => size * (1 - share)), share]
      return { ...tree, children, sizes: normalizeSizes(sizes) }
    }
    return {
      kind: 'split',
      id: splitId,
      axis,
      children: before(side) ? [leaf, tree] : [tree, leaf],
      sizes: [0.5, 0.5],
    }
  }
  if (tree.kind === 'pane') {
    return tree
  }
  const index = tree.children.findIndex((child) => child.id === targetId)
  if (index !== -1 && tree.axis === axis) {
    const children = [...tree.children]
    const sizes = [...tree.sizes]
    const half = (sizes[index] ?? 1 / children.length) / 2
    const at = before(side) ? index : index + 1
    sizes[index] = half
    children.splice(at, 0, leaf)
    sizes.splice(at, 0, half)
    return { ...tree, children, sizes: normalizeSizes(sizes) }
  }
  const children = tree.children.map((child) => splitPaneLeaf(child, targetId, side, leaf, splitId))
  return children.every((child, index) => child === tree.children[index])
    ? tree
    : { ...tree, children }
}

/**
 * Take a pane out. Its share goes to its siblings in proportion, a split left
 * with one child gives way to that child, and a child split along its new
 * parent's axis merges into it. Null when the last pane goes.
 */
export function removePaneLeaf<Page>(tree: PaneTree<Page>, id: string): PaneTree<Page> | null {
  if (tree.kind === 'pane') {
    return tree.id === id ? null : tree
  }
  let changed = false
  const children: PaneTree<Page>[] = []
  const sizes: number[] = []
  for (const [index, child] of tree.children.entries()) {
    const next = removePaneLeaf(child, id)
    if (next !== child) {
      changed = true
    }
    if (next === null) {
      continue
    }
    const share = tree.sizes[index] ?? 1 / tree.children.length
    if (next.kind === 'split' && next.axis === tree.axis) {
      for (const [inner, grandchild] of next.children.entries()) {
        children.push(grandchild)
        sizes.push(share * (next.sizes[inner] ?? 1 / next.children.length))
      }
      changed = true
      continue
    }
    children.push(next)
    sizes.push(share)
  }
  if (!changed) {
    return tree
  }
  if (children.length === 0) {
    return null
  }
  if (children.length === 1) {
    return children[0]!
  }
  return { ...tree, children, sizes: normalizeSizes(sizes) }
}

/** Set one split's shares (normalized). */
export function resizePaneSplit<Page>(
  tree: PaneTree<Page>,
  splitId: string,
  sizes: readonly number[],
): PaneTree<Page> {
  if (tree.kind === 'pane') {
    return tree
  }
  if (tree.id === splitId) {
    if (sizes.length !== tree.children.length) {
      return tree
    }
    const next = normalizeSizes(sizes)
    return next.every((size, index) => Math.abs(size - (tree.sizes[index] ?? 0)) < 1e-6)
      ? tree
      : { ...tree, sizes: next }
  }
  const children = tree.children.map((child) => resizePaneSplit(child, splitId, sizes))
  return children.every((child, index) => child === tree.children[index])
    ? tree
    : { ...tree, children }
}

/** Every split gets equal shares again. */
export function equalizePaneSplits<Page>(tree: PaneTree<Page>): PaneTree<Page> {
  if (tree.kind === 'pane') {
    return tree
  }
  const children = tree.children.map((child) => equalizePaneSplits(child))
  const share = 1 / children.length
  const sameSizes = tree.sizes.every((size) => Math.abs(size - share) < 1e-6)
  return sameSizes && children.every((child, index) => child === tree.children[index])
    ? tree
    : { ...tree, children, sizes: children.map(() => share) }
}

/** Exchange the places of two panes. */
export function swapPaneLeaves<Page>(
  tree: PaneTree<Page>,
  first: string,
  second: string,
): PaneTree<Page> {
  const one = findPaneLeaf(tree, first)
  const two = findPaneLeaf(tree, second)
  if (one === null || two === null || one === two) {
    return tree
  }
  return mapPaneLeaves(tree, (leaf) => (leaf.id === first ? two : leaf.id === second ? one : leaf))
}

/** The box of every pane in the unit square. */
export function paneRects<Page>(tree: PaneTree<Page>): Map<string, PaneRect> {
  const rects = new Map<string, PaneRect>()
  const visit = (node: PaneTree<Page>, rect: PaneRect): void => {
    if (node.kind === 'pane') {
      rects.set(node.id, rect)
      return
    }
    let offset = 0
    for (const [index, child] of node.children.entries()) {
      const share = node.sizes[index] ?? 1 / node.children.length
      visit(
        child,
        node.axis === 'row'
          ? {
              x: rect.x + offset * rect.width,
              y: rect.y,
              width: share * rect.width,
              height: rect.height,
            }
          : {
              x: rect.x,
              y: rect.y + offset * rect.height,
              width: rect.width,
              height: share * rect.height,
            },
      )
      offset += share
    }
  }
  visit(tree, { x: 0, y: 0, width: 1, height: 1 })
  return rects
}

const EPSILON = 1e-6

/**
 * The pane next to `id` in `direction`: of the panes whose near edge touches
 * this pane's far edge, the one sharing the most of that edge. Null at the
 * tree's border.
 */
export function neighbourPane<Page>(
  tree: PaneTree<Page>,
  id: string,
  direction: PaneDirection,
): string | null {
  const rects = paneRects(tree)
  const from = rects.get(id)
  if (from === undefined) {
    return null
  }
  const horizontal = direction === 'left' || direction === 'right'
  let best: { id: string; overlap: number } | null = null
  for (const [other, rect] of rects) {
    if (other === id) {
      continue
    }
    const touches =
      direction === 'right'
        ? Math.abs(rect.x - (from.x + from.width)) < EPSILON
        : direction === 'left'
          ? Math.abs(rect.x + rect.width - from.x) < EPSILON
          : direction === 'down'
            ? Math.abs(rect.y - (from.y + from.height)) < EPSILON
            : Math.abs(rect.y + rect.height - from.y) < EPSILON
    if (!touches) {
      continue
    }
    const overlap = horizontal
      ? Math.min(rect.y + rect.height, from.y + from.height) - Math.max(rect.y, from.y)
      : Math.min(rect.x + rect.width, from.x + from.width) - Math.max(rect.x, from.x)
    if (overlap > EPSILON && (best === null || overlap > best.overlap)) {
      best = { id: other, overlap }
    }
  }
  return best?.id ?? null
}

/** The pane a swap trades places with: the next one in its split, else the previous. */
export function swapPartner<Page>(tree: PaneTree<Page>, id: string): string | null {
  if (tree.kind === 'pane') {
    return null
  }
  const index = tree.children.findIndex((child) => child.kind === 'pane' && child.id === id)
  if (index !== -1) {
    const partner = tree.children[index + 1] ?? tree.children[index - 1]
    if (partner === undefined) {
      return null
    }
    const leaves = paneLeaves(partner)
    return (index + 1 < tree.children.length ? leaves[0] : leaves.at(-1))?.id ?? null
  }
  for (const child of tree.children) {
    const partner = swapPartner(child, id)
    if (partner !== null) {
      return partner
    }
  }
  return null
}
