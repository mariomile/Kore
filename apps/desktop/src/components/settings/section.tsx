import { useState, type ReactElement, type ReactNode } from 'react'
import { ChevronDown } from '@/components/icons'
import { cn } from '@/lib/utils'
import { settingsSectionDomId, settingsSectionTitle, type SettingsSectionId } from './sections'

/**
 * Where a section's collapsed choice is remembered between launches.
 * Best-effort, like the theme mirrors — unavailable storage just means every
 * card opens in its default state.
 */
function collapseStorageKey(id: SettingsSectionId): string {
  return `kore.settings.section-collapsed:${id}`
}

function readCollapsed(id: SettingsSectionId, fallback: boolean): boolean {
  try {
    const stored = localStorage.getItem(collapseStorageKey(id))
    return stored === null ? fallback : stored === '1'
  } catch {
    return fallback
  }
}

function writeCollapsed(id: SettingsSectionId, collapsed: boolean): void {
  try {
    localStorage.setItem(collapseStorageKey(id), collapsed ? '1' : '0')
  } catch {
    // Storage is unavailable; the preference lives for this session only.
  }
}

interface SettingsSectionProps {
  /**
   * Which {@link SETTINGS_SECTIONS} entry this card renders. Supplies the
   * heading text and the DOM anchor the sticky navigator jumps to.
   */
  id: SettingsSectionId
  /** The card's rows, separated by space and tone alone (no divider lines). */
  children: ReactNode
  /** Start folded until the user opens it (technical details behind "Advanced"). */
  defaultCollapsed?: boolean
}

/**
 * The settings page idiom (the original app's): a small section heading over
 * a card on the sunken surface tone, its rows separated by space alone. Every card is
 * registered in the sections registry so the navigator can list and target it.
 *
 * The heading doubles as a disclosure: clicking it folds the card away so a
 * long settings page can be tidied down to its headings. The choice sticks
 * per section (localStorage) and starts expanded unless `defaultCollapsed`.
 */
export function SettingsSection({
  id,
  children,
  defaultCollapsed = false,
}: SettingsSectionProps): ReactElement {
  const title = settingsSectionTitle(id)
  const [collapsed, setCollapsed] = useState(() => readCollapsed(id, defaultCollapsed))

  const toggle = (): void => {
    const next = !collapsed
    setCollapsed(next)
    writeCollapsed(id, next)
  }

  return (
    <section id={settingsSectionDomId(id)} aria-label={title} className="mt-8 first:mt-0">
      <h2 className="px-1 text-[13px] font-semibold text-text">
        <button
          type="button"
          aria-expanded={!collapsed}
          onClick={toggle}
          className="group flex w-full items-center gap-1.5 rounded-md text-left"
        >
          <span>{title}</span>
          <ChevronDown
            aria-hidden
            className={cn(
              'size-3.5 text-text-muted transition-transform duration-150 group-hover:text-text-secondary',
              collapsed && '-rotate-90',
            )}
          />
        </button>
      </h2>
      {collapsed ? null : <div className="mt-2 rounded-xl bg-surface-sunken py-1">{children}</div>}
    </section>
  )
}
