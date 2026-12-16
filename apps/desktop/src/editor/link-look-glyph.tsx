import type { ReactElement } from 'react'
import type { LinkLook } from '@kore/core'

/** The names the four looks go by, in the "Show link as" menu and Settings. */
export const LINK_LOOK_LABELS: Readonly<Record<LinkLook, string>> = {
  mention: 'Mention',
  card: 'Card',
  preview: 'Preview',
  plain: 'Plain link',
}

/** Each look drawn as its own shape: a pill, a card, a filled preview, a rule. */
export function LookGlyph({ look }: { look: LinkLook }): ReactElement {
  return (
    <svg
      viewBox="0 0 30 20"
      aria-hidden
      className="h-4 w-6 shrink-0 text-text-muted"
      fill={look === 'preview' ? 'currentColor' : 'none'}
      fillOpacity={look === 'preview' ? 0.35 : undefined}
      stroke="currentColor"
      strokeLinecap="round"
      strokeWidth={1.5}
    >
      {look === 'mention' ? <rect x="1.5" y="6" width="27" height="8" rx="4" /> : null}
      {look === 'card' || look === 'preview' ? (
        <rect x="2.5" y="2.5" width="25" height="15" rx="4" />
      ) : null}
      {look === 'plain' ? <path d="M4 14h22" /> : null}
    </svg>
  )
}
