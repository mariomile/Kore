import { useLayoutEffect, useRef, useState, type ReactElement } from 'react'
import { Chat, CheckCircle, NoteEdit, Notes, Plus } from '@/components/icons'
import { cn } from '@/lib/utils'
import { haptic } from '@/lib/haptics'
import { useSlidingIndicator } from '@/mobile/use-sliding-indicator'
import { useTabBarScrolledAway } from '@/mobile/chrome-visibility'
import { TabHoldMenu, type TabHold } from '@/mobile/tab-hold-menu'
import { useLongPress } from '@/mobile/use-long-press'
import type { Route } from '@/routing/route'

export type MobileTab = 'daily' | 'all' | 'tasks'

/** The tab whose root screen a route shows, or `null` for stacked screens. */
export function tabRootFor(route: Route): MobileTab | null {
  switch (route.kind) {
    case 'today':
    case 'daily':
      return 'daily'
    case 'notes':
    case 'allNotes':
    case 'search':
      return 'all'
    case 'tasks':
      return 'tasks'
    default:
      return null
  }
}

interface MobileTabBarProps {
  tab: MobileTab
  onSelect: (tab: MobileTab) => void
  onChat: () => void
  onCapture: () => void
  /** Fade the bar out (the chat sheet covers it) without unmounting it. */
  hidden?: boolean
}

/**
 * Floating navigation capsules: Daily, All and Tasks on the left, Chat and
 * new-note capture on the right. The shell hides them while typing. Chat is
 * not a tab: it opens as a sheet over the current screen, grown out of its
 * button, so the button also publishes its centre as
 * `--mobile-chat-origin-x` / `-y` for the sheet's transform origin.
 *
 * The bar publishes its measured height as `--mobile-tab-bar-height` on the
 * document root, so viewport-anchored elements (the sync status pill) can
 * sit above it without hardcoding its size. The variable clears on unmount
 * (the keyboard-up state), leaving consumers their own fallback.
 */
export function MobileTabBar({
  tab,
  onSelect,
  onChat,
  onCapture,
  hidden = false,
}: MobileTabBarProps): ReactElement {
  const navRef = useRef<HTMLElement | null>(null)
  const chatRef = useRef<HTMLButtonElement | null>(null)
  const indicatorRef = useRef<HTMLSpanElement | null>(null)

  const scrolledAway = useTabBarScrolledAway()
  // The last hold stays set after the menu closes, so it animates out.
  const [hold, setHold] = useState<TabHold | null>(null)
  const [holdOpen, setHoldOpen] = useState(false)
  const openHold = (next: TabHold): void => {
    setHold(next)
    setHoldOpen(true)
  }
  const chatHold = useLongPress<HTMLButtonElement>((anchor) => openHold({ tab: 'chat', anchor }))

  useSlidingIndicator(navRef, indicatorRef, tab)

  useLayoutEffect(() => {
    const nav = navRef.current
    const root = document.documentElement
    if (nav === null) {
      return
    }
    const publish = (): void => {
      root.style.setProperty('--mobile-tab-bar-height', `${nav.offsetHeight}px`)
      publishChatOrigin(chatRef.current)
    }
    publish()
    // Content-sized: the height moves with rotation (safe-area padding).
    const observer = new ResizeObserver(publish)
    observer.observe(nav)
    return () => {
      observer.disconnect()
      root.style.removeProperty('--mobile-tab-bar-height')
    }
    // The origin stays published after unmount (keyboard up): the sheet
    // still closes into where the button rests.
  }, [])

  return (
    <nav
      ref={navRef}
      aria-label="Sections"
      data-scrolled-away={scrolledAway ? '' : undefined}
      aria-hidden={hidden || undefined}
      inert={hidden}
      className={cn(
        'mobile-nav-bar pointer-events-none absolute inset-x-0 bottom-0 z-40 flex justify-center pt-3 transition-[transform,opacity] duration-300 ease-[cubic-bezier(0.32,0.72,0,1)] motion-reduce:transition-none',
        scrolledAway && 'translate-y-[calc(100%+0.5rem)]',
        hidden && 'opacity-0 duration-150',
      )}
      style={{
        paddingBottom: 'max(env(safe-area-inset-bottom), 0.75rem)',
        paddingLeft: 'max(env(safe-area-inset-left), 1rem)',
        paddingRight: 'max(env(safe-area-inset-right), 1rem)',
      }}
    >
      <span
        ref={indicatorRef}
        data-testid="mobile-tab-indicator"
        aria-hidden
        className="pointer-events-none absolute top-0 left-0 z-10 rounded-full bg-foreground/10 opacity-0 transition-[transform,width,height,opacity] duration-200 ease-swift motion-reduce:transition-none"
      />
      <div className="flex w-full max-w-md items-center justify-between gap-4">
        <div className="mobile-nav-capsule flex max-w-56 flex-1 p-1">
          <TabButton
            tab="daily"
            label="Daily"
            icon={<NoteEdit aria-hidden className="size-6" />}
            active={tab === 'daily'}
            onClick={() => onSelect('daily')}
            onHold={(anchor) => openHold({ tab: 'daily', anchor })}
          />
          <TabButton
            tab="all"
            label="Notes"
            icon={<Notes aria-hidden className="size-6" />}
            active={tab === 'all'}
            onClick={() => onSelect('all')}
            onHold={(anchor) => openHold({ tab: 'all', anchor })}
          />
          <TabButton
            tab="tasks"
            label="Tasks"
            icon={<CheckCircle aria-hidden className="size-6" />}
            active={tab === 'tasks'}
            onClick={() => onSelect('tasks')}
          />
        </div>
        <div className="mobile-nav-capsule flex shrink-0 p-1">
          <button
            ref={chatRef}
            type="button"
            aria-label="Chat"
            {...chatHold.handlers}
            onClick={(event) => {
              if (chatHold.consumeClick()) {
                return
              }
              haptic('action')
              publishChatOrigin(event.currentTarget)
              onChat()
            }}
            className="relative z-20 flex size-12 items-center justify-center rounded-full text-foreground/55 transition-[color,transform] duration-150 active:scale-90 motion-reduce:transition-none"
          >
            <Chat aria-hidden className="size-6" />
          </button>
          <button
            type="button"
            aria-label="New"
            onClick={() => {
              haptic('action')
              onCapture()
            }}
            className="relative z-20 flex size-12 items-center justify-center rounded-full transition-transform duration-150 active:scale-90 motion-reduce:transition-none"
          >
            <span className="flex size-8 items-center justify-center rounded-full bg-foreground text-background">
              <Plus aria-hidden className="size-6" />
            </span>
          </button>
        </div>
      </div>
      {hold !== null ? (
        <TabHoldMenu
          hold={hold}
          open={holdOpen}
          onClose={() => setHoldOpen(false)}
          onChat={onChat}
        />
      ) : null}
    </nav>
  )
}

/** Publish a button's centre as the chat sheet's grow/shrink origin. */
function publishChatOrigin(button: HTMLElement | null): void {
  if (button === null) {
    return
  }
  const rect = button.getBoundingClientRect()
  const root = document.documentElement
  root.style.setProperty('--mobile-chat-origin-x', `${rect.left + rect.width / 2}px`)
  root.style.setProperty('--mobile-chat-origin-y', `${rect.top + rect.height / 2}px`)
}

function TabButton({
  tab,
  label,
  icon,
  active,
  onClick,
  onHold,
}: {
  tab: MobileTab
  label: string
  icon: ReactElement
  active: boolean
  onClick: () => void
  /** Hold the tab for its recent places (Tasks has none). */
  onHold?: (anchor: HTMLElement) => void
}): ReactElement {
  const hold = useLongPress<HTMLButtonElement>((anchor) => onHold?.(anchor), onHold !== undefined)
  return (
    <button
      type="button"
      data-sliding-value={tab}
      aria-label={label}
      aria-current={active ? 'page' : undefined}
      {...hold.handlers}
      // A selection tick on every tab press, including the two taps
      // that make Daily's double-tap-to-today gesture.
      onClick={() => {
        if (hold.consumeClick()) {
          return
        }
        haptic('selection')
        onClick()
      }}
      className={cn(
        'relative z-20 flex h-12 min-w-12 flex-1 items-center justify-center rounded-full transition-[color,transform] duration-150 active:scale-90 motion-reduce:transition-none',
        active
          ? 'text-foreground [--icon-stroke-scale:1.25]'
          : 'text-foreground/55 active:bg-foreground/5',
      )}
    >
      {/* The active tab draws its glyph a weight heavier, the way iOS fills
          the selected tab's symbol (Solar has no matching filled hand). */}
      {icon}
    </button>
  )
}
