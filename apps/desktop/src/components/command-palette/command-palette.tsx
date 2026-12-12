import {
  memo,
  useEffect,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
  type ReactElement,
} from 'react'
import { Command } from 'cmdk'
import {
  describeSearchFilters,
  parseHighlights,
  parseSearchQuery,
  sameNameFolderHints,
} from '@kore/core'
import { Bookmark, BookmarkPlus, CalendarDays, Close, Note } from '@/components/icons'
import { getIsComposing, isModEvent } from '@meowdown/core'
import { Kbd } from '@/components/kbd'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { SidebarIconSlot } from '@/components/sidebar/sidebar-icon-slot'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { runCommand } from '@/lib/commands/registry'
import type { CommandContext } from '@/lib/commands/types'
import { formatDayLabel } from '@/lib/dates'
import { firstIndexProgressLabel, useFirstIndexProgress } from '@/lib/use-first-index-progress'
import { cn } from '@/lib/utils'
import type { ModClickEvent } from '@/lib/windows/open-in-new-window'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath } from '@/routing/route'
import { COMMAND_ICONS, FALLBACK_COMMAND_ICON } from './command-icons'
import type { NoteEntry } from './entries'
import { NotePreview } from './note-preview'
import { usePalette } from './palette-provider'
import { SearchFilterChips } from './search-filter-chips'
import { usePaletteResults } from './use-palette-results'

/**
 * The ⌘K palette (Plan 08): one keyboard surface for find / navigate / do.
 * cmdk owns traversal (↑/↓/Enter/Esc) and we own ranking (`shouldFilter`
 * off — the index already ordered everything). Empty query = recent notes
 * (the recall feed, decided); `>` filters to commands.
 *
 * Note modes render two panes — results beside a live preview of the
 * highlighted note (cmdk's selection, mirrored via controlled `value`).
 * Command mode (`>`) stays the original single narrow column.
 */

interface CommandPaletteProps {
  /** The capabilities commands run with (built by the shortcuts hook's owner). */
  context: CommandContext
}

const Snippet = memo(function Snippet({ snippet }: { snippet: string }): ReactElement {
  return (
    <span className="block truncate text-xs text-text-muted">
      {parseHighlights(snippet).map((segment, i) =>
        segment.highlighted ? (
          <mark key={i} className="rounded-sm bg-accent-soft px-0.5">
            {segment.text}
          </mark>
        ) : (
          <span key={i}>{segment.text}</span>
        ),
      )}
    </span>
  )
})

interface PendingNoteClick {
  path: string
  event: ModClickEvent
}

export function CommandPalette({ context }: CommandPaletteProps): ReactElement | null {
  const { open, query, setQuery, closePalette } = usePalette()
  const { settings, updateSettings } = useSettings()
  const { sections, resultsSettled, searchFailed } = usePaletteResults(open, query)
  // Two notes with one name read the same: their folder tells them apart.
  const folderHints = useMemo(() => sameNameFolderHints(sections.notes), [sections.notes])
  const navigateNoteLink = useNoteLinkNavigation()
  // cmdk's `onSelect` exposes only the selected value, not its originating
  // click. Capture the modifiers before cmdk's own click handler, then consume
  // them exactly once from `onSelect`; keyboard Enter has no captured click.
  const pendingNoteClickRef = useRef<PendingNoteClick | null>(null)
  // cmdk's highlighted item, mirrored so the preview pane can follow it. Reset
  // on close so a reopened palette highlights its first result, not the last
  // session's pick.
  const [selectedValue, setSelectedValue] = useState('')
  // Reset on close so a reopened palette highlights its first result, not the
  // last session's pick. Adjusting during render avoids a prop-syncing effect.
  const [appliedOpen, setAppliedOpen] = useState(open)
  if (appliedOpen !== open) {
    setAppliedOpen(open)
    if (!open) {
      setSelectedValue('')
    }
  }
  // Each new result set highlights its top note. Without this, cmdk keeps any
  // still-valid selection — and commands match synchronously while notes load
  // async, so the first command would stay highlighted over the top hit. Keyed
  // on the list's *content*, not array identity, so a refetch or deferred-query
  // settle that reproduces the same list never moves a selection the user made;
  // the selection rides in a ref for the same reason. With no notes at all, a
  // stale note selection clears so cmdk's first-item default can highlight a
  // matching command (Enter must always have a target).
  const selectedValueRef = useRef(selectedValue)
  const notesRef = useRef(sections.notes)
  useEffect(() => {
    selectedValueRef.current = selectedValue
    notesRef.current = sections.notes
  })
  const notesKey = sections.notes.map((entry) => entry.path).join('\n')
  useEffect(() => {
    if (!open) {
      return
    }
    const notes = notesRef.current
    if (notes.length > 0) {
      if (!notes.some((entry) => entry.path === selectedValueRef.current)) {
        setSelectedValue(notes[0]!.path)
      }
    } else if (!selectedValueRef.current.startsWith('command:')) {
      setSelectedValue('')
    }
  }, [open, notesKey])

  if (!open) {
    return null
  }

  const openNote = (entry: NoteEntry): void => {
    const pendingClick = pendingNoteClickRef.current
    pendingNoteClickRef.current = null
    navigateNoteLink({
      target: routeForPath(entry.path),
      openInSplit: pendingClick?.path === entry.path && isModEvent(pendingClick.event),
    })
    closePalette()
  }

  // Saved searches: recalled from the empty palette, saved from a typed
  // query. Only a *filtered* query (one carrying `#tag`/`is:`/… tokens) offers
  // saving — a plain text query is a jump, not a view worth keeping, and the
  // extra row would steal cmdk's default highlight from notes and commands.
  const savedSearches = settings.savedSearches
  const trimmedQuery = query.trim()
  const alreadySaved = savedSearches.some((saved) => saved.query === trimmedQuery)
  const parsedQuery = parseSearchQuery(trimmedQuery)
  const offerSave = trimmedQuery !== '' && parsedQuery.filtered && !alreadySaved
  const saveSearch = (): void => {
    updateSettings({
      savedSearches: [...savedSearches, { id: crypto.randomUUID(), query: trimmedQuery }],
    })
  }
  const removeSavedSearch = (id: string): void => {
    updateSettings({ savedSearches: savedSearches.filter((saved) => saved.id !== id) })
  }

  // Width follows the palette's *mode*, not the result count: note modes keep
  // the preview pane (placeholder included) so the frame never jumps while
  // results stream in; `>` command mode stays the narrow single column.
  const splitLayout = !sections.commandsOnly
  const selectedNote = splitLayout
    ? (sections.notes.find((entry) => entry.path === selectedValue) ?? null)
    : null

  return (
    // The overlay is ours (no portal): click-outside closes, Esc closes below.
    // z-50 puts it over the editor's own floating chrome (the selection's AI
    // button sits at z-40 and used to show through the palette).
    <div
      className="animate-in fade-in-0 fixed inset-0 z-50 flex items-start justify-center bg-scrim/20 pt-[12vh] duration-150 ease-swift"
      onPointerDown={closePalette}
      data-testid="palette-overlay"
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Command palette"
        className={cn(
          'animate-in fade-in-0 zoom-in-95 slide-in-from-top-2 w-full duration-150 ease-swift',
          splitLayout ? 'max-w-4xl' : 'max-w-xl',
        )}
        onPointerDown={(event) => {
          event.stopPropagation() // clicks inside must not close
        }}
      >
        <Command
          label="Command palette"
          shouldFilter={false}
          value={selectedValue}
          onValueChange={setSelectedValue}
          onKeyDown={(event: KeyboardEvent<HTMLDivElement>) => {
            if (getIsComposing()) {
              // preventDefault keeps cmdk's root handler from selecting the
              // highlighted item on the Enter that commits the composition.
              if (event.key === 'Enter') {
                event.preventDefault()
              }
              return
            }
            // cmdk dispatches its custom select event after this handler. Drop
            // any abandoned pointer intent so Enter can never inherit it.
            if (event.key === 'Enter') {
              pendingNoteClickRef.current = null
            }
            if (event.key === 'Escape') {
              event.preventDefault()
              closePalette()
            }
          }}
          className="kore-palette"
        >
          <Command.Input
            autoFocus
            value={query}
            onValueChange={setQuery}
            placeholder="Search notes, or > for commands…"
            className="kore-palette-input"
          />
          {splitLayout ? (
            <SearchFilterChips chips={describeSearchFilters(parsedQuery.filters)} />
          ) : null}
          <div className={cn(splitLayout && 'flex h-[min(60vh,36rem)]')}>
            <Command.List
              className={cn('kore-palette-list', splitLayout && 'kore-palette-list-split')}
            >
              {searchFailed ? (
                <div role="alert" className="kore-palette-empty">
                  Search unavailable — the index didn’t answer.
                </div>
              ) : null}
              {resultsSettled && !searchFailed ? (
                <Command.Empty className="kore-palette-empty">
                  <NoResults />
                </Command.Empty>
              ) : null}
              {trimmedQuery === '' && savedSearches.length > 0 ? (
                <Command.Group heading="Saved searches" className="kore-palette-group">
                  {savedSearches.map((saved) => (
                    <Command.Item
                      key={saved.id}
                      value={`saved:${saved.id}`}
                      onSelect={() => setQuery(saved.query)}
                      className="kore-palette-item"
                    >
                      <span className="flex items-center gap-2.5">
                        <SidebarIconSlot>
                          <Bookmark aria-hidden className="size-3.5" />
                        </SidebarIconSlot>
                        <span className="min-w-0 flex-1 truncate text-sm">{saved.query}</span>
                        <button
                          type="button"
                          aria-label={`Remove saved search “${saved.query}”`}
                          onPointerDown={(event) => {
                            event.preventDefault()
                            event.stopPropagation()
                          }}
                          onClick={(event) => {
                            event.preventDefault()
                            event.stopPropagation()
                            removeSavedSearch(saved.id)
                          }}
                          className="shrink-0 rounded-sm p-0.5 text-text-muted opacity-0 transition-opacity hover:text-text focus-visible:opacity-100 group-hover:opacity-100 [[data-selected=true]_&]:opacity-100"
                        >
                          <Close aria-hidden className="size-3.5" />
                        </button>
                      </span>
                    </Command.Item>
                  ))}
                </Command.Group>
              ) : null}
              {sections.notes.length > 0 ? (
                <Command.Group
                  heading={query.trim() === '' ? 'Recent' : 'Notes'}
                  className="kore-palette-group"
                >
                  {sections.notes.map((entry) => {
                    const Icon = entry.date !== null ? CalendarDays : Note
                    return (
                      <Command.Item
                        key={entry.path}
                        value={entry.path}
                        onClickCapture={(event) => {
                          pendingNoteClickRef.current = {
                            path: entry.path,
                            event: { metaKey: event.metaKey, ctrlKey: event.ctrlKey },
                          }
                        }}
                        onSelect={() => openNote(entry)}
                        className="kore-palette-item"
                      >
                        <span className="flex items-center gap-2.5">
                          <SidebarIconSlot>
                            <Icon aria-hidden className="size-3.5" />
                          </SidebarIconSlot>
                          <span className="min-w-0 flex-1">
                            <span className="block truncate text-sm">
                              {entry.phrase !== null
                                ? entry.phrase
                                : entry.date !== null
                                  ? formatDayLabel(entry.date, settings.dateFormat)
                                  : entry.title}
                            </span>
                            {entry.phrase !== null && entry.date !== null ? (
                              <span className="block truncate text-xs text-text-muted">
                                {formatDayLabel(entry.date, settings.dateFormat)}
                              </span>
                            ) : null}
                            {entry.snippet !== null ? <Snippet snippet={entry.snippet} /> : null}
                          </span>
                          {folderHints.has(entry.path) ? (
                            <span className="max-w-32 shrink-0 truncate text-xs text-text-muted">
                              {folderHints.get(entry.path)}
                            </span>
                          ) : null}
                        </span>
                      </Command.Item>
                    )
                  })}
                </Command.Group>
              ) : null}
              {sections.commands.length > 0 ? (
                <Command.Group heading="Commands" className="kore-palette-group">
                  {sections.commands.map((command) => {
                    const Icon = COMMAND_ICONS[command.id] ?? FALLBACK_COMMAND_ICON
                    return (
                      <Command.Item
                        key={command.id}
                        value={`command:${command.id}`}
                        onSelect={() => {
                          pendingNoteClickRef.current = null
                          closePalette()
                          void runCommand(command.id, context)
                        }}
                        className="kore-palette-item"
                      >
                        <span className="flex items-center gap-2.5">
                          <SidebarIconSlot>
                            <Icon aria-hidden className="size-3.5" />
                          </SidebarIconSlot>
                          <span className="min-w-0 flex-1 truncate text-sm">{command.title}</span>
                          {command.keybinding ? (
                            <ShortcutKeys binding={command.keybinding} />
                          ) : null}
                        </span>
                      </Command.Item>
                    )
                  })}
                </Command.Group>
              ) : null}
              {offerSave ? (
                <Command.Group heading="Search" className="kore-palette-group">
                  <Command.Item
                    value="save-search"
                    onSelect={saveSearch}
                    className="kore-palette-item"
                  >
                    <span className="flex items-center gap-2.5">
                      <SidebarIconSlot>
                        <BookmarkPlus aria-hidden className="size-3.5" />
                      </SidebarIconSlot>
                      <span className="min-w-0 flex-1 truncate text-sm">
                        Save search “{trimmedQuery}”
                      </span>
                    </span>
                  </Command.Item>
                </Command.Group>
              ) : null}
            </Command.List>
            {splitLayout ? (
              <div className="min-w-0 flex-1 overflow-y-auto border-l border-border">
                {selectedNote !== null ? (
                  // A stable key keeps the preview pane mounted as the highlight
                  // moves between results (↑/↓): the entry prop updates and the
                  // query refetches by its own path-scoped key, so an arrow-key
                  // press no longer unmounts/remounts the whole preview subtree.
                  <NotePreview key="note-preview" entry={selectedNote} />
                ) : (
                  <div className="flex h-full items-center justify-center text-sm text-text-muted">
                    No note selected
                  </div>
                )}
              </div>
            ) : null}
          </div>
          <div
            aria-hidden
            className="flex items-center gap-4 border-t border-border px-3.5 py-2 text-[11px] text-text-muted"
          >
            <span className="flex items-center gap-1.5">
              <Kbd>↑</Kbd>
              <Kbd>↓</Kbd> Navigate
            </span>
            <span className="flex items-center gap-1.5">
              <Kbd>↩</Kbd> Open
            </span>
            <span className="flex items-center gap-1.5">
              <Kbd>esc</Kbd> Close
            </span>
            {splitLayout ? <SearchFootnote /> : null}
          </div>
        </Command>
      </div>
    </div>
  )
}

/**
 * The empty list's line. While a first index is still reading the vault,
 * "no results" only means "not read yet" (the footer says how far it is).
 */
function NoResults(): ReactElement {
  return <>{useFirstIndexProgress() === null ? 'No results' : 'No results yet'}</>
}

/**
 * The search footer's right corner: the filter syntax, or, while a first
 * index is still reading the vault, how far it is. Until it ends the results
 * are only the notes read so far, and nothing else in the palette says so.
 */
function SearchFootnote(): ReactElement {
  const progress = useFirstIndexProgress()
  if (progress === null) {
    return (
      <span className="ml-auto truncate font-mono">
        "phrase" -word tag: path: file: [prop:value]
      </span>
    )
  }
  return (
    <span className="ml-auto flex min-w-0 items-center gap-1.5 tabular-nums">
      <span className="size-1.5 flex-none rounded-full bg-accent motion-safe:animate-pulse" />
      <span className="truncate">{firstIndexProgressLabel(progress)}</span>
    </span>
  )
}
