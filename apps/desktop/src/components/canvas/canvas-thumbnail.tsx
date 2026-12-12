import { memo, type ReactElement } from 'react'
import { canvasThumbnail, type CanvasDocument, type CanvasThumbnailNode } from '@kore/core'
import { canvasColor, canvasTint } from './canvas-colors'

/** Label size as a share of the board's width: one card title reads at card size. */
const LABEL_SHARE = 1 / 26
/** Below this share of the board's width a title is a speck at card size: bars instead. */
const MIN_TITLE_SHARE = 1 / 70
/** Average glyph width as a share of the font size, to fit a label to its card. */
const GLYPH_SHARE = 0.56

function stroke(color: string | null): string {
  const css = canvasColor(color)
  return css === null ? 'var(--color-border-strong)' : `color-mix(in srgb, ${css} 60%, transparent)`
}

function fitted(label: string, room: number, size: number): string | null {
  const chars = Math.floor(room / (size * GLYPH_SHARE))
  if (chars < 3) {
    return null
  }
  return label.length <= chars ? label : `${label.slice(0, chars - 1)}…`
}

function ThumbnailNode({
  node,
  size,
  titled,
}: {
  node: CanvasThumbnailNode
  size: number
  /** Whether titles are large enough to read; past that a card shows only a bar. */
  titled: boolean
}): ReactElement {
  const radius = Math.min(size * 0.7, node.width / 6, node.height / 6)
  if (node.kind === 'group') {
    const label =
      !titled || node.label === null ? null : fitted(node.label, node.width - size, size)
    return (
      <g>
        <rect
          x={node.x}
          y={node.y}
          width={node.width}
          height={node.height}
          rx={radius}
          fill={node.color === null ? 'var(--color-surface-hover)' : canvasTint(node.color, 10)}
          stroke={stroke(node.color)}
          strokeDasharray="4 3"
          vectorEffect="non-scaling-stroke"
        />
        {label === null ? null : (
          <text
            x={node.x + size * 0.5}
            y={node.y - size * 0.4}
            fontSize={size}
            className="fill-text-muted"
          >
            {label}
          </text>
        )}
      </g>
    )
  }
  const pad = size * 0.7
  const label =
    !titled || node.label === null ? null : fitted(node.label, node.width - pad * 2, size)
  const fitsLabel = label !== null && node.height > size * 2
  const bars = fitsLabel ? Math.min(3, Math.floor((node.height - size * 2.6) / (size * 0.9))) : 0
  return (
    <g>
      <rect
        x={node.x}
        y={node.y}
        width={node.width}
        height={node.height}
        rx={radius}
        fill={canvasTint(node.color, 14)}
        stroke={stroke(node.color)}
        vectorEffect="non-scaling-stroke"
      />
      {fitsLabel ? (
        <text
          x={node.x + pad}
          y={node.y + pad + size * 0.8}
          fontSize={size}
          fontWeight={600}
          className="fill-text"
        >
          {label}
        </text>
      ) : (
        <rect
          x={node.x + pad}
          y={node.y + node.height / 2 - size * 0.2}
          width={Math.max(0, (node.width - pad * 2) * 0.6)}
          height={size * 0.4}
          rx={size * 0.2}
          className="fill-text-muted"
          opacity={0.35}
        />
      )}
      {Array.from({ length: bars }, (_, index) => (
        <rect
          key={index}
          x={node.x + pad}
          y={node.y + pad + size * 1.7 + index * size * 0.9}
          width={Math.max(0, (node.width - pad * 2) * (index % 2 === 0 ? 0.85 : 0.6))}
          height={size * 0.32}
          rx={size * 0.16}
          className="fill-text-muted"
          opacity={0.35}
        />
      ))}
    </g>
  )
}

/**
 * A canvas shrunk to fit a card: its groups, cards (tinted by their colour,
 * titled by their first line where it fits) and arrows, drawn from the
 * file's own geometry. Null for an empty board.
 */
export const CanvasThumbnail = memo(function CanvasThumbnail({
  canvas,
}: {
  canvas: CanvasDocument
}): ReactElement | null {
  const thumbnail = canvasThumbnail(canvas)
  if (thumbnail === null) {
    return null
  }
  const { viewBox } = thumbnail
  // Titles scale with the board, but never past what its typical card can
  // hold: a row of narrow cards still reads a word or two each.
  const cardWidths = thumbnail.nodes
    .filter((node) => node.kind !== 'group')
    .map((node) => node.width)
    .sort((left, right) => left - right)
  const typical = cardWidths[Math.floor(cardWidths.length / 2)] ?? viewBox.width
  const span = Math.max(viewBox.width, viewBox.height * 1.6)
  const size = Math.min(span * LABEL_SHARE, typical / 9)
  const titled = size >= span * MIN_TITLE_SHARE
  return (
    <svg
      aria-hidden
      viewBox={`${viewBox.x} ${viewBox.y} ${viewBox.width} ${viewBox.height}`}
      preserveAspectRatio="xMidYMid meet"
      className="size-full overflow-visible font-sans"
    >
      {thumbnail.nodes
        .filter((node) => node.kind === 'group')
        .map((node) => (
          <ThumbnailNode key={node.id} node={node} size={size} titled={titled} />
        ))}
      {thumbnail.edges.map((path, index) => (
        <path
          key={index}
          d={path}
          fill="none"
          stroke="var(--color-border-strong)"
          strokeWidth={1.5}
          vectorEffect="non-scaling-stroke"
        />
      ))}
      {thumbnail.nodes
        .filter((node) => node.kind !== 'group')
        .map((node) => (
          <ThumbnailNode key={node.id} node={node} size={size} titled={titled} />
        ))}
    </svg>
  )
})
