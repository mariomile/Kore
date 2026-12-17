import type { ReactElement, ReactNode } from 'react'
import { LINK_LOOKS, type LinkLook, type PasteLinkSite } from '@kore/core'
import { Globe } from '@/components/icons'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import { brandPath } from '@/editor/link-card-dom'
import { LINK_LOOK_LABELS, LookGlyph } from '@/editor/link-look-glyph'
import { useSettings } from '@/providers/settings-provider'
import { SettingsSection } from './section'

export type LinkLookKey = 'pasteLinkLookYouTube' | 'pasteLinkLookX' | 'pasteLinkLookOther'

/** One site group with its own default look: Mac and iPhone list the same three. */
export interface SiteRow {
  readonly site: PasteLinkSite
  readonly key: LinkLookKey
  readonly label: string
}

export const LINK_SITE_ROWS: readonly SiteRow[] = [
  { site: 'youtube', key: 'pasteLinkLookYouTube', label: 'YouTube videos' },
  { site: 'x', key: 'pasteLinkLookX', label: 'X posts' },
  { site: 'other', key: 'pasteLinkLookOther', label: 'Other links' },
]

export const LOOK_ITEMS = LINK_LOOKS.map((look) => ({ value: look, label: LINK_LOOK_LABELS[look] }))

/** The site's real mark in a round tile; any other page gets the globe. */
function SiteMark({ site }: { site: PasteLinkSite }): ReactNode {
  return (
    <span className="flex size-8 shrink-0 items-center justify-center rounded-full bg-surface-active text-text">
      {site === 'other' ? (
        <Globe className="size-4" />
      ) : (
        <svg viewBox="0 0 24 24" aria-hidden className="size-4" fill="currentColor">
          <path d={brandPath(site === 'youtube' ? 'youtube' : 'x')} />
        </svg>
      )}
    </span>
  )
}

function lookOf(value: unknown): LinkLook | undefined {
  return LINK_LOOKS.find((look) => look === value)
}

/**
 * How a web address pasted alone on an empty line reads, by site: YouTube
 * videos and X posts as the real thing, other pages as a card, unless
 * changed here. Applied at paste time, so changing it never restyles a note;
 * one link changes from its own menu. Kore Native has the same three.
 */
export function LinksSection(): ReactElement {
  const { settings, updateSettings } = useSettings()

  return (
    <SettingsSection id="links">
      <div className="px-4 py-3.5">
        <p className="text-xs text-text-muted">
          How a link you paste on its own line reads. Right-click any link to change it.
        </p>
        <div className="mt-3 flex flex-col gap-2.5">
          {LINK_SITE_ROWS.map(({ site, key, label }) => (
            <div key={site} className="flex items-center gap-3">
              <SiteMark site={site} />
              <span className="min-w-0 flex-1 truncate text-sm font-medium text-text">{label}</span>
              <Select
                value={settings[key]}
                items={LOOK_ITEMS}
                onValueChange={(value) => {
                  const look = lookOf(value)
                  if (look !== undefined) updateSettings({ [key]: look })
                }}
              >
                <SelectTrigger aria-label={label} className="w-36 shrink-0">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {LINK_LOOKS.map((look) => (
                    <SelectItem key={look} value={look}>
                      <span className="flex items-center gap-2">
                        <LookGlyph look={look} />
                        {LINK_LOOK_LABELS[look]}
                      </span>
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          ))}
        </div>
      </div>
    </SettingsSection>
  )
}
