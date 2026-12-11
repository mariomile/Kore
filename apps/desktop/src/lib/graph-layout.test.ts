import { describe, expect, it } from 'vitest'
import {
  createGraphLayout,
  isSettled,
  reheatGraphLayout,
  settleGraphLayout,
  stepGraphLayout,
  stepGraphLayoutUntil,
  type GraphLayoutTick,
} from './graph-layout'

function distance(a: { x: number; y: number }, b: { x: number; y: number }): number {
  return Math.hypot(a.x - b.x, a.y - b.y)
}

describe('graph layout', () => {
  it('settles the linked pair near the spring length, everything finite', () => {
    const layout = createGraphLayout(['a', 'b', 'c', 'd'])
    const edges = [{ source: 0, target: 1, weight: 1 }]
    settleGraphLayout(layout, edges)

    expect(isSettled(layout)).toBe(true)
    for (const node of layout.nodes) {
      expect(Number.isFinite(node.x)).toBe(true)
      expect(Number.isFinite(node.y)).toBe(true)
    }
    // The spring holds the linked pair near its ideal length; repulsion keeps
    // every pair apart (no two nodes collapse onto each other).
    const [a, b] = layout.nodes
    expect(distance(a!, b!)).toBeGreaterThan(60)
    expect(distance(a!, b!)).toBeLessThan(180)
    for (const [i, first] of layout.nodes.entries()) {
      for (const second of layout.nodes.slice(i + 1)) {
        expect(distance(first, second)).toBeGreaterThan(20)
      }
    }
  })

  it('is deterministic: the same graph settles into the same picture', () => {
    const edges = [
      { source: 0, target: 1, weight: 2 },
      { source: 1, target: 2, weight: 1 },
    ]
    const first = createGraphLayout(['a', 'b', 'c'])
    const second = createGraphLayout(['a', 'b', 'c'])
    settleGraphLayout(first, edges)
    settleGraphLayout(second, edges)
    expect(first.nodes).toEqual(second.nodes)
  })

  it('never moves a pinned node and reheats for re-solving', () => {
    const layout = createGraphLayout(['a', 'b'])
    const pinned = layout.nodes[0]!
    pinned.pinned = true
    const { x, y } = pinned
    settleGraphLayout(layout, [{ source: 0, target: 1, weight: 1 }])
    expect(pinned.x).toBe(x)
    expect(pinned.y).toBe(y)

    expect(isSettled(layout)).toBe(true)
    reheatGraphLayout(layout)
    expect(isSettled(layout)).toBe(false)
  })

  it('keeps a big graph inside a fittable span', () => {
    // A vault-sized graph: mostly unlinked notes around a linked core. Before
    // the per-tick travel cap this "settled" hundreds of thousands of units
    // wide, which no zoom level could frame — the map read as an empty canvas.
    const count = 1200
    const layout = createGraphLayout(Array.from({ length: count }, (_, index) => `note-${index}`))
    const linked = Math.floor(count * 0.4)
    const edges = Array.from({ length: count * 2 }, (_, index) => ({
      source: (index * 7) % linked,
      target: (index * 13 + 1) % linked,
      weight: 1,
    }))
    settleGraphLayout(layout, edges)

    let minX = Infinity
    let minY = Infinity
    let maxX = -Infinity
    let maxY = -Infinity
    for (const node of layout.nodes) {
      expect(Number.isFinite(node.x)).toBe(true)
      expect(Number.isFinite(node.y)).toBe(true)
      minX = Math.min(minX, node.x)
      maxX = Math.max(maxX, node.x)
      minY = Math.min(minY, node.y)
      maxY = Math.max(maxY, node.y)
    }
    // Comfortably framed by the canvas's 0.15 minimum scale, with room to
    // spare: a 1000px viewport shows a 6600-unit span at that zoom.
    expect(Math.max(maxX - minX, maxY - minY)).toBeLessThan(6000)
  })

  it('keeps sized circles from overlapping in a dense cluster', () => {
    // A dense core: 300 notes, each linked to a dozen others, sized like the
    // Graph view sizes them. Springs pack such a core tighter than its
    // circles; collision has to pull them apart.
    const count = 300
    const ids = Array.from({ length: count }, (_, index) => `note-${index}`)
    const edges = Array.from({ length: count * 12 }, (_, index) => ({
      source: index % count,
      target: (index * 37 + 11) % count,
      weight: 1,
    })).filter((edge) => edge.source !== edge.target)
    const radii = ids.map((_, index) => (index < 10 ? 30 : 14))
    const overlaps = (layout: ReturnType<typeof createGraphLayout>): number => {
      let total = 0
      for (const [i, first] of layout.nodes.entries()) {
        for (const [j, second] of layout.nodes.entries()) {
          if (j > i && distance(first, second) < (radii[i] ?? 0) + (radii[j] ?? 0)) {
            total += 1
          }
        }
      }
      return total
    }
    const points = createGraphLayout(ids)
    settleGraphLayout(points, edges)
    const circles = createGraphLayout(ids, radii)
    settleGraphLayout(circles, edges)
    // Collision is summed in the quadtree's exact leaves, so a rare pair a
    // far cell approximates can stay touching; the stack of coins is gone.
    const before = overlaps(points)
    expect(before).toBeGreaterThan(20)
    expect(overlaps(circles)).toBeLessThan(before / 10)
  })

  it('lands where whole steps land when its ticks are spread over many calls', () => {
    const ids = Array.from({ length: 300 }, (_, index) => `n${index}`)
    const edges = ids.slice(1).map((_, index) => ({ source: index, target: index + 1, weight: 1 }))
    const whole = createGraphLayout(ids)
    const sliced = createGraphLayout(ids)
    for (let step = 0; step < 5; step += 1) stepGraphLayout(whole, edges)
    // A deadline already past still repels one batch per call.
    let tick: GraphLayoutTick | null = null
    let calls = 0
    while (sliced.alpha > whole.alpha || tick !== null) {
      tick = stepGraphLayoutUntil(sliced, edges, -Infinity, tick)
      calls += 1
    }
    expect(calls).toBeGreaterThan(5)
    expect(sliced.nodes).toEqual(whole.nodes)
  })

  it('steps an empty layout without dividing by zero', () => {
    const layout = createGraphLayout([])
    stepGraphLayout(layout, [])
    expect(layout.nodes).toEqual([])
  })
})
