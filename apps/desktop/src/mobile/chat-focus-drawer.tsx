import { useDeferredValue, useMemo, useState, type ReactElement } from 'react'
import { MAX_NOTE_MENTIONS, type ChatFocusNote } from '@kore/core'
import { ChevronDown, Note, Notebook } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { haptic } from '@/lib/haptics'
import { FolderRow } from '@/mobile/folder-row'
import { displayTitleSegments, useNoteSearchFeed } from '@/mobile/note-search-feed'
import { buildAllNotesSearch, EMPTY_ALL_NOTES_FILTERS } from '@/mobile/search-filters/filter-state'
import { SearchInput } from '@/mobile/search-input'
import { useChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'

/**
 * The composer's scope chip: the whole vault, or the notes the conversation
 * is focused on (the first one named, the rest counted). A tap opens
 * {@link ChatFocusDrawer} to change it.
 */
export function ChatFocusChip({ onPress }: { onPress: () => void }): ReactElement | null {
  const { focusNotes } = useChatSession()
  const { graph } = useGraph()
  if (graph === null) {
    return null
  }
  const first = focusNotes[0]
  return (
    <div className="px-2.5 pt-2.5">
      <button
        type="button"
        onClick={onPress}
        aria-label={
          first === undefined
            ? `Chat about all notes in ${graph.name}. Change`
            : `Chat about ${focusNotes.map((note) => note.title).join(', ')}. Change`
        }
        className="inline-flex max-w-full items-center gap-2.5 rounded-xl bg-surface-hover py-1.5 pr-3 pl-1.5 transition-transform duration-150 ease-swift active:scale-[0.97] motion-reduce:transition-none"
      >
        <span className="flex size-8 shrink-0 items-center justify-center rounded-lg border border-border bg-surface text-text">
          {first === undefined ? (
            <Notebook aria-hidden className="size-4" />
          ) : (
            <Note aria-hidden className="size-4" />
          )}
        </span>
        <span className="flex min-w-0 flex-col text-left leading-tight" aria-hidden>
          <span className="truncate text-sm font-semibold text-text">
            {first?.title ?? 'All notes'}
          </span>
          <span className="truncate text-xs text-text-muted">
            {first === undefined
              ? graph.name
              : focusNotes.length === 1
                ? 'This note'
                : `+ ${focusNotes.length - 1} more`}
          </span>
        </span>
        <ChevronDown aria-hidden className="size-3.5 shrink-0 text-text-muted" />
      </button>
    </div>
  )
}

interface ChatFocusDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
}

/**
 * What the chat reads from, as a sheet: All notes (the model searches the
 * whole vault on its own), or up to {@link MAX_NOTE_MENTIONS} notes picked
 * from the recent-first feed or a search, each of which then rides every
 * message with its current content. Picks apply on Done; closing the sheet
 * any other way keeps the focus as it was.
 */
export function ChatFocusDrawer({ open, onOpenChange }: ChatFocusDrawerProps): ReactElement {
  const { focusNotes, setFocusNotes } = useChatSession()
  return (
    <Drawer open={open} onOpenChange={onOpenChange}>
      <DrawerContent className="h-[85dvh]">
        {open ? (
          <FocusPicker
            initial={focusNotes}
            onDone={(notes) => {
              haptic('success')
              setFocusNotes(notes)
              onOpenChange(false)
            }}
          />
        ) : null}
      </DrawerContent>
    </Drawer>
  )
}

function FocusPicker({
  initial,
  onDone,
}: {
  initial: ChatFocusNote[]
  onDone: (notes: ChatFocusNote[]) => void
}): ReactElement {
  const { graph } = useGraph()
  const [picked, setPicked] = useState<ChatFocusNote[]>(initial)
  const [query, setQuery] = useState('')
  const deferredQuery = useDeferredValue(query)
  const search = useMemo(
    () => buildAllNotesSearch(deferredQuery, EMPTY_ALL_NOTES_FILTERS, null),
    [deferredQuery],
  )
  const { feed } = useNoteSearchFeed(search)
  const notes = useMemo(
    () =>
      (feed?.hits ?? []).slice(0, 60).map(
        (hit): ChatFocusNote => ({
          path: hit.path,
          title: displayTitleSegments(hit)
            .map((segment) => segment.text)
            .join(''),
        }),
      ),
    [feed],
  )
  const pickedPaths = new Set(picked.map((note) => note.path))
  const full = picked.length >= MAX_NOTE_MENTIONS

  const toggle = (note: ChatFocusNote): void => {
    haptic('selection')
    setPicked((current) =>
      current.some((entry) => entry.path === note.path)
        ? current.filter((entry) => entry.path !== note.path)
        : current.length >= MAX_NOTE_MENTIONS
          ? current
          : [...current, note],
    )
  }

  return (
    <>
      <div className="grid grid-cols-[1fr_auto_1fr] items-center px-4 pt-4">
        <span aria-hidden />
        <DrawerTitle className="px-0 pt-0 text-center text-[17px] font-semibold">
          Chat about
        </DrawerTitle>
        <Button
          variant="ghost"
          className="justify-self-end rounded-full px-3 text-[17px] font-semibold text-accent"
          onClick={() => onDone(picked)}
        >
          Done
        </Button>
      </div>
      <DrawerBody className="flex min-h-0 flex-1 flex-col px-4">
        <SearchInput
          placeholder="Find notes…"
          aria-label="Find notes"
          value={query}
          onValueChange={setQuery}
        />
        <div className="-mx-2 min-h-0 flex-1 overflow-y-auto pt-2 pb-6">
          <ul aria-label="Chat focus">
            {query === '' ? (
              <FolderRow
                icon={<Notebook className="size-[18px]" />}
                name="All notes"
                detail={graph?.name ?? ''}
                checked={picked.length === 0}
                checkedLabel="Selected"
                onPress={() => {
                  haptic('selection')
                  setPicked([])
                }}
              />
            ) : null}
            {/* Picked notes lead the unfiltered list, so a pick is never lost
                below the recent feed. */}
            {query === ''
              ? picked.map((note) => (
                  <FolderRow
                    key={`picked-${note.path}`}
                    icon={<Note className="size-[18px]" />}
                    name={note.title}
                    detail={parentFolder(note.path)}
                    checked
                    checkedLabel="Selected"
                    onPress={() => toggle(note)}
                  />
                ))
              : null}
          </ul>
          <h3 className="px-2 pt-3 pb-1 text-[13px] font-medium text-text-muted">
            {full ? `Up to ${MAX_NOTE_MENTIONS} notes` : query === '' ? 'Recent notes' : 'Notes'}
          </h3>
          <ul aria-label="Notes">
            {notes
              .filter((note) => query !== '' || !pickedPaths.has(note.path))
              .map((note) => (
                <FolderRow
                  key={note.path}
                  icon={<Note className="size-[18px]" />}
                  name={note.title}
                  detail={parentFolder(note.path)}
                  checked={pickedPaths.has(note.path)}
                  checkedLabel="Selected"
                  onPress={() => toggle(note)}
                />
              ))}
          </ul>
        </div>
      </DrawerBody>
    </>
  )
}

/** The folder a note lives in, for the row's detail line; empty at the root. */
function parentFolder(path: string): string {
  const slash = path.lastIndexOf('/')
  return slash === -1 ? '' : path.slice(0, slash)
}
