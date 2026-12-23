import type { ReactElement } from 'react'
import type { GraphInfo } from '@kore/core'
import { revealItemInDir } from '@tauri-apps/plugin-opener'
import {
  Chart,
  Check,
  Download,
  FolderOpen,
  History,
  Locate,
  Refresh,
  Settings,
} from '@/components/icons'
import { APP_NAME } from '@/lib/app-name'
import { GraphSwatch } from '@/components/graph-swatch'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { SidebarIconSlot } from '@/components/sidebar/sidebar-icon-slot'
import { Button } from '@/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuSub,
  DropdownMenuSubContent,
  DropdownMenuSubTrigger,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { useGraphColors } from '@/hooks/use-graph-colors'
import { useHomeDir } from '@/hooks/use-home-dir'
import { keybindingFor } from '@/lib/commands/app-commands'
import { runCommand } from '@/lib/commands/registry'
import type { CommandContext } from '@/lib/commands/types'
import { DEFAULT_GRAPH_COLOR, GRAPH_COLOR_OPTIONS } from '@/lib/graph-colors'
import { displayGraphPath } from '@/lib/graph-path-display'
import { cn } from '@/lib/utils'
import { isMainWindow } from '@/lib/windows/window-role'
import { useGraph } from '@/providers/graph-provider'
import { useSync, type BackupState } from '@/providers/sync-provider'
import { useUpdate } from '@/providers/update-provider'
import { useRouter } from '@/routing/router'

const MENU_ITEM_CLASS = 'gap-2 px-2 py-1.5 text-[13px] text-text-secondary'
const SETTINGS_BINDING = keybindingFor('settings.open')
const INSIGHTS_BINDING = keybindingFor('nav.insights')

function graphSwitchBindingFor(index: number): string | null {
  // Recent rows are zero-based; `graph.switchN` commands and keycaps are one-based.
  return keybindingFor(`graph.switch${index + 1}`)
}

/**
 * The quiet backup indicator: nothing when backed up (or not set up), a
 * pulsing accent dot while backing up, amber when offline with queued
 * changes, red when backup needs attention. Detail lives in Settings.
 */
function backupDot(backup: BackupState): { className: string; label: string } | null {
  if (backup.phase !== 'connected' || backup.status.state === 'idle') {
    return null
  }
  switch (backup.status.state) {
    case 'syncing':
      return { className: 'bg-accent motion-safe:animate-pulse', label: 'Syncing' }
    case 'offline':
      return { className: 'bg-warning', label: 'Sync waiting for a connection' }
    case 'error':
      return {
        className: 'bg-danger',
        label:
          backup.status.errorKind === 'massDeletion'
            ? 'Sync paused — see Settings'
            : 'Sync failed — see Settings',
      }
  }
}

/**
 * The sidebar footer: the graph's color swatch and name on the left — a
 * dropdown menu for switching to a recent graph, opening this graph's
 * Insights, recoloring this graph, or the OS folder picker. The swatch
 * pulses while the graph indexes; a small
 * dot reports backup state. The menu content matches the trigger width, so
 * it stays inset from the sidebar edges.
 */
interface GraphFooterProps {
  graph: GraphInfo
  /** Commands run with this — the same context the palette/shortcuts use. */
  context: CommandContext
}

export function GraphFooter({ graph, context }: GraphFooterProps): ReactElement {
  const { recents, indexing, openRecent, chooseGraph } = useGraph()
  const { colorFor, setColor } = useGraphColors()
  const home = useHomeDir()
  const currentColor = colorFor(graph.root) ?? DEFAULT_GRAPH_COLOR
  const { backup } = useSync()
  const { route } = useRouter()
  const dot = backupDot(backup)
  const settingsActive = route.kind === 'settings'

  return (
    <div className="flex items-center gap-1 px-2 py-3">
      <DropdownMenu>
        <Tooltip>
          <TooltipTrigger
            delay={700}
            render={
              <DropdownMenuTrigger
                render={
                  <Button
                    type="button"
                    variant="ghost"
                    // Swatch on the rows' 18px icon slot, name on their label line.
                    className="group h-auto min-w-0 flex-1 justify-start gap-3 px-2.5 py-1 text-left"
                  >
                    <SidebarIconSlot>
                      <GraphSwatch
                        color={colorFor(graph.root)}
                        className={cn('size-3.5 rounded', indexing && 'motion-safe:animate-pulse')}
                      />
                    </SidebarIconSlot>
                    <span className="min-w-0 truncate text-xs font-medium text-text-secondary transition-colors duration-100 group-hover:text-text">
                      {graph.name}
                    </span>
                    {dot !== null ? (
                      <>
                        <span
                          aria-hidden
                          className={cn('h-1.5 w-1.5 flex-none rounded-full', dot.className)}
                        />
                        <span role="status" className="sr-only">
                          {dot.label}
                        </span>
                      </>
                    ) : null}
                    {indexing ? (
                      <span role="status" className="sr-only">
                        Indexing
                      </span>
                    ) : null}
                  </Button>
                }
              />
            }
          />
          <TooltipContent>{displayGraphPath(graph.root, home ?? undefined)}</TooltipContent>
        </Tooltip>
        <DropdownMenuContent aria-label="Switch vault" side="top" sideOffset={6}>
          {recents.map((recent, index) => {
            const current = recent.root === graph.root
            const binding = graphSwitchBindingFor(index)
            return (
              <Tooltip key={recent.root}>
                <TooltipTrigger
                  delay={700}
                  render={
                    <DropdownMenuItem
                      onClick={() => {
                        if (!current) {
                          void openRecent(recent.root)
                        }
                      }}
                      className={MENU_ITEM_CLASS}
                    >
                      <GraphSwatch color={colorFor(recent.root)} className="size-3.5 rounded-sm" />
                      <span className="min-w-0 flex-1 truncate">{recent.name}</span>
                      {current ? (
                        <Check aria-hidden className="size-3.5 shrink-0 text-accent" />
                      ) : binding !== null ? (
                        <ShortcutKeys binding={binding} className="text-[10px]" />
                      ) : null}
                    </DropdownMenuItem>
                  }
                />
                <TooltipContent side="right">
                  {displayGraphPath(recent.root, home ?? undefined)}
                </TooltipContent>
              </Tooltip>
            )
          })}
          {recents.length > 0 ? <DropdownMenuSeparator /> : null}
          <DropdownMenuItem
            onClick={() => void runCommand('nav.insights', context)}
            className={MENU_ITEM_CLASS}
          >
            <Chart aria-hidden className="size-3.5 shrink-0" />
            <span className="min-w-0 flex-1 truncate">Insights</span>
            {INSIGHTS_BINDING !== null ? (
              <ShortcutKeys binding={INSIGHTS_BINDING} className="text-[10px]" />
            ) : null}
          </DropdownMenuItem>
          <DropdownMenuItem
            onClick={() => void runCommand('nav.activity', context)}
            className={MENU_ITEM_CLASS}
          >
            <History aria-hidden className="size-3.5 shrink-0" />
            <span className="min-w-0 flex-1 truncate">Activity</span>
          </DropdownMenuItem>
          <DropdownMenuSub>
            <DropdownMenuSubTrigger className={MENU_ITEM_CLASS}>
              <GraphSwatch color={currentColor} className="size-3.5 rounded-sm" />
              <span className="min-w-0 flex-1 truncate">Vault color</span>
            </DropdownMenuSubTrigger>
            <DropdownMenuSubContent aria-label="Vault color">
              {GRAPH_COLOR_OPTIONS.map((option) => (
                <DropdownMenuItem
                  key={option.id}
                  onClick={() => setColor(graph.root, option.id)}
                  className={MENU_ITEM_CLASS}
                >
                  <GraphSwatch color={option.id} className="size-3.5 rounded-sm" />
                  <span className="min-w-0 flex-1">{option.label}</span>
                  {option.id === currentColor ? (
                    <Check aria-hidden className="size-3.5 shrink-0 text-accent" />
                  ) : null}
                </DropdownMenuItem>
              ))}
            </DropdownMenuSubContent>
          </DropdownMenuSub>
          <DropdownMenuItem
            onClick={() => {
              void revealItemInDir(graph.root).catch((cause: unknown) => {
                console.error('open graph folder failed:', cause)
              })
            }}
            className={MENU_ITEM_CLASS}
          >
            <Locate aria-hidden className="size-3.5 shrink-0" />
            <span className="min-w-0 flex-1 truncate">Reveal vault in Finder</span>
          </DropdownMenuItem>
          {/* Graph switching re-roots every window; note windows hide it. */}
          {isMainWindow() ? (
            <DropdownMenuItem onClick={() => void chooseGraph()} className={MENU_ITEM_CLASS}>
              <FolderOpen aria-hidden className="size-3.5 shrink-0" />
              <span className="min-w-0 flex-1 truncate">Open another vault…</span>
            </DropdownMenuItem>
          ) : null}
          <DropdownMenuItem
            onClick={() => void runCommand('settings.open', context)}
            className={MENU_ITEM_CLASS}
          >
            <Settings aria-hidden className="size-3.5 shrink-0" />
            <span className="min-w-0 flex-1 truncate">User settings</span>
          </DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>
      <SidebarUpdateButton />
      <Tooltip>
        <TooltipTrigger
          render={
            <Button
              type="button"
              variant="ghost"
              size="icon-sm"
              aria-label="Open settings"
              aria-current={settingsActive ? 'page' : undefined}
              onClick={() => void runCommand('settings.open', context)}
              className={cn(
                'size-7 shrink-0 text-text-muted transition-colors duration-100 hover:bg-surface-hover hover:text-text-secondary',
                settingsActive ? 'bg-surface-hover text-text' : null,
              )}
            >
              <SidebarIconSlot>
                <Settings aria-hidden className="size-3.5" />
              </SidebarIconSlot>
            </Button>
          }
        />
        <TooltipContent>
          Settings {SETTINGS_BINDING && <ShortcutKeys binding={SETTINGS_BINDING} />}
        </TooltipContent>
      </Tooltip>
    </div>
  )
}

interface UpdateButtonSpec {
  readonly label: string
  readonly tooltip: string
  readonly icon: 'download' | 'refresh'
  readonly onClick: (() => void) | undefined
  readonly tone: string
  readonly pulse: boolean
}

function updateButtonSpec(
  state: ReturnType<typeof useUpdate>['state'],
  actions: { readonly install: () => Promise<void>; readonly restart: () => Promise<void> },
): UpdateButtonSpec | null {
  const accent = 'text-accent hover:bg-accent-soft hover:text-accent'
  switch (state.phase) {
    case 'available':
      if (state.dismissed) {
        return null
      }
      return {
        label: `Install update ${state.version}`,
        tooltip: `Update available — install ${APP_NAME} ${state.version}`,
        icon: 'download',
        onClick: () => void actions.install(),
        tone: accent,
        pulse: false,
      }
    case 'downloading': {
      // A background install stays out of sight until it has landed.
      if (state.silent) {
        return null
      }
      const label =
        state.percent !== null
          ? `Downloading update ${state.version} (${state.percent}%)`
          : `Downloading update ${state.version}`
      return {
        label,
        tooltip: label,
        icon: 'download',
        onClick: undefined,
        tone: accent,
        pulse: true,
      }
    }
    case 'ready':
      if (state.dismissed) {
        return null
      }
      return {
        label: `Restart to open ${APP_NAME} ${state.version}`,
        tooltip: `${APP_NAME} ${state.version} is installed — restart now or on next launch`,
        icon: 'refresh',
        onClick: () => void actions.restart(),
        tone: accent,
        pulse: false,
      }
    case 'error':
      return state.during === 'install'
        ? {
            label: 'Retry update install',
            tooltip: 'Update failed — click to retry',
            icon: 'download',
            onClick: () => void actions.install(),
            tone: 'text-danger hover:bg-surface-hover hover:text-danger',
            pulse: false,
          }
        : null
    default:
      return null
  }
}

/**
 * Quiet sidebar download control for desktop app updates: absent while up to
 * date, surfaces next to Settings as soon as an update is available, shows
 * progress while the user's own download runs, and offers a one-click restart
 * once installed. A background install shows nothing until it has landed, and
 * a prompt the user dismissed stays gone for the run.
 */
function SidebarUpdateButton(): ReactElement | null {
  const { supported, state, install, restart } = useUpdate()
  const spec = supported ? updateButtonSpec(state, { install, restart }) : null
  if (spec === null) {
    return null
  }
  const iconClass = cn('size-3.5', spec.pulse && 'motion-safe:animate-pulse')
  return (
    <Tooltip>
      <TooltipTrigger
        render={
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            aria-label={spec.label}
            disabled={spec.onClick === undefined}
            onClick={spec.onClick}
            className={cn(
              'size-7 shrink-0 transition-colors duration-100 disabled:opacity-70',
              spec.tone,
            )}
          >
            <SidebarIconSlot>
              {spec.icon === 'refresh' ? (
                <Refresh aria-hidden className={iconClass} />
              ) : (
                <Download aria-hidden className={iconClass} />
              )}
            </SidebarIconSlot>
          </Button>
        }
      />
      <TooltipContent>{spec.tooltip}</TooltipContent>
    </Tooltip>
  )
}
