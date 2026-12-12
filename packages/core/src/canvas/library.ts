import { listAttachments } from '../graph/commands'
import { validateNameSegment } from '../indexing/folder-tree'
import { isCanvasPath, type CanvasDocument, type CanvasNode } from './canvas-file'
import { writeCanvasFile } from './files'
import { canvasBounds, layoutCanvasEdges } from './geometry'

/**
 * The Canvases page's model: which boards the vault holds, which are
 * archived, how each one looks shrunk to a card, and where a new one goes.
 */

/** One `.canvas` file, as the Canvases page lists it. */
export interface CanvasEntry {
  /** Vault-relative path. */
  readonly path: string
  /** Last-modified time in epoch milliseconds. */
  readonly modifiedMs: number
  /** It sits under a folder named `archive`/`archived`: listed apart, collapsed. */
  readonly archived: boolean
}

const ARCHIVE_SEGMENT = /^archived?$/i

/** Whether `path` lies inside a folder named `archive` or `archived`, at any depth. */
export function isArchivedPath(path: string): boolean {
  return path
    .split('/')
    .slice(0, -1)
    .some((segment) => ARCHIVE_SEGMENT.test(segment.trim()))
}

/** Every `.canvas` file in the vault, most recently edited first. */
export async function listCanvasEntries(generation?: number): Promise<CanvasEntry[]> {
  const files = await listAttachments(generation)
  return files
    .filter((file) => isCanvasPath(file.path))
    .map((file) => ({
      path: file.path,
      modifiedMs: file.modifiedMs,
      archived: isArchivedPath(file.path),
    }))
    .sort(
      (left, right) => right.modifiedMs - left.modifiedMs || left.path.localeCompare(right.path),
    )
}

/** The folder a `.canvas` path sits in; `''` for the vault root. */
export function canvasFolder(path: string): string {
  const slash = path.lastIndexOf('/')
  return slash === -1 ? '' : path.slice(0, slash)
}

/**
 * The path for a new canvas named `name` in `folder` (`''` = vault root),
 * numbered (`Name 2`, `Name 3`…) past any canvas already there, compared
 * case-insensitively as macOS does. Throws on a name a file can't carry.
 */
export function newCanvasPath(folder: string, name: string, existing: Iterable<string>): string {
  const base = name
    .trim()
    .replace(/\.canvas$/i, '')
    .trim()
  const problem = validateNameSegment(base, 'Canvas')
  if (problem !== null) {
    throw new Error(problem)
  }
  const taken = new Set([...existing].map((path) => path.toLowerCase()))
  const prefix = folder === '' ? '' : `${folder.replace(/\/+$/, '')}/`
  for (let n = 1; ; n += 1) {
    const path = `${prefix}${n === 1 ? base : `${base} ${n}`}.canvas`
    if (!taken.has(path.toLowerCase())) {
      return path
    }
  }
}

/** An empty board in JSON Canvas 1.0, as Obsidian writes a new one. */
export const EMPTY_CANVAS_SOURCE = '{"nodes":[],"edges":[]}\n'

/** Create an empty canvas named `name` in `folder`; returns its path. */
export async function createCanvasFile(
  folder: string,
  name: string,
  generation: number,
): Promise<string> {
  const existing = (await listAttachments(generation)).map((file) => file.path)
  const path = newCanvasPath(folder, name, existing)
  await writeCanvasFile(path, EMPTY_CANVAS_SOURCE, generation)
  return path
}

/** One card of a canvas thumbnail, in canvas coordinates. */
export interface CanvasThumbnailNode {
  readonly id: string
  readonly kind: CanvasNode['type']
  readonly x: number
  readonly y: number
  readonly width: number
  readonly height: number
  /** As written in the file (`"1"`–`"6"` or hex); null when unset. */
  readonly color: string | null
  /** Its first line of text, file name, link host or group label; null when none. */
  readonly label: string | null
}

/** A canvas shrunk to its shapes: what a Canvases card draws. */
export interface CanvasThumbnail {
  /** The board's bounds, padded: the SVG `viewBox`. */
  readonly viewBox: { x: number; y: number; width: number; height: number }
  /** Groups first, then cards, each in file order (z-order). */
  readonly nodes: readonly CanvasThumbnailNode[]
  /** SVG path data of each edge. */
  readonly edges: readonly string[]
}

/** A thumbnail draws at most this many cards: past it, shapes are specks. */
const THUMBNAIL_MAX_NODES = 300
const LABEL_MAX = 48

function firstLine(markdown: string): string | null {
  for (const raw of markdown.split('\n')) {
    const line = raw
      .replace(/^\s*(?:#{1,6}\s+|[-*+]\s+(?:\[.\]\s+)?|>\s*|\d+\.\s+)/, '')
      .replaceAll(
        /!?\[\[([^\]|#]*)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]/g,
        (_m, target: string, alias?: string) => alias ?? target.split('/').at(-1) ?? target,
      )
      .replaceAll(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
      .replaceAll(/[*_`~]/g, '')
      .trim()
    if (line !== '') {
      return line.length > LABEL_MAX ? `${line.slice(0, LABEL_MAX - 1)}…` : line
    }
  }
  return null
}

function nodeLabel(node: CanvasNode): string | null {
  switch (node.type) {
    case 'text':
      return firstLine(node.text)
    case 'file':
      return (node.file.split('/').at(-1) ?? node.file).replace(/\.md$/i, '')
    case 'link':
      try {
        return new URL(node.url).host.replace(/^www\./, '')
      } catch {
        return node.url
      }
    case 'group':
      return node.label
  }
}

/** The thumbnail of `canvas`, or null when it has no cards. */
export function canvasThumbnail(canvas: CanvasDocument): CanvasThumbnail | null {
  const bounds = canvasBounds(canvas.nodes)
  if (bounds === null) {
    return null
  }
  const pad = Math.max(bounds.width, bounds.height) * 0.04
  const kept = canvas.nodes.slice(0, THUMBNAIL_MAX_NODES)
  const keptIds = new Set(kept.map((node) => node.id))
  const ordered = [
    ...kept.filter((node) => node.type === 'group'),
    ...kept.filter((node) => node.type !== 'group'),
  ]
  return {
    viewBox: {
      x: bounds.x - pad,
      y: bounds.y - pad,
      width: bounds.width + pad * 2,
      height: bounds.height + pad * 2,
    },
    nodes: ordered.map((node) => ({
      id: node.id,
      kind: node.type,
      x: node.x,
      y: node.y,
      width: node.width,
      height: node.height,
      color: node.color,
      label: nodeLabel(node),
    })),
    edges: layoutCanvasEdges({
      nodes: kept,
      edges: canvas.edges.filter((edge) => keptIds.has(edge.fromNode) && keptIds.has(edge.toNode)),
    }).map((layout) => layout.path),
  }
}
