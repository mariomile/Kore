import { useEffect, useMemo, useRef, useState, type ReactElement, type ReactNode } from 'react'
import { Priority, getVirtualElementFromRange, type EditorExtension } from '@meowdown/core'
import { useEditor, useExtension, useKeymap } from '@meowdown/react'
import { defineUpdateHandler, definePlugin, union } from '@prosekit/core'
import { Plugin, TextSelection } from '@prosekit/pm/state'
import {
  foldKey,
  suggestWikiLinkTargets,
  wikiLinkSafe,
  type DateFormat,
  type NoteTypeBadge,
} from '@kore/core'
import { ShortcutKeys } from '@/components/shortcut-keys'
import {
  Command,
  CommandEmpty,
  CommandInput,
  CommandItem,
  CommandList,
} from '@/components/ui/command'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { Popover, PopoverContent } from '@/components/ui/popover'
import { SearchInput } from '@/mobile/search-input'
import { haptic } from '@/lib/haptics'
import { isTouchEditorSurface } from '@/lib/platform-surface'
import {
  NotePickerIcon,
  notePickerRow,
  suggestionTypeBadges,
  type NotePickerRow,
  type NotePickerRowKind,
} from './note-picker-row'
import {
  LINK_WORD_BINDING,
  linkRangeToNote,
  nextWordEnd,
  openLinkPicker,
  openLinkPickerOnWord,
  registerLinkPickerOpener,
  trackForceClick,
  selectionLinkRange,
  unregisterLinkPickerOpener,
  urlFromQuery,
  type LinkPeekHandler,
  type SelectionLinkRange,
} from './link-selection'
import { SelectionBubble } from './selection-bubble'

/** ⌘K on a selection opens the Link picker (on a link, meowdown edits it). */
export const LINK_SELECTION_BINDING = 'Mod-k'

const PLACEHOLDER = 'Search notes or paste a link'

interface LinkChoice {
  readonly insertText: string
  readonly row: NotePickerRow
}

interface LinkPickerProps {
  /** How daily notes read in the rows (the user's `dateFormat`). */
  readonly dateFormat: DateFormat
  /** Whether the note offers the AI selection menu (the bubble's second button). */
  readonly aiEnabled: boolean
  /** Opens meowdown's AI selection menu on the current selection. */
  readonly onOpenAi: () => void
  /** Peeks the note a force-clicked (or ⌥-clicked) `[[link]]` names. */
  readonly onPeekLink?: LinkPeekHandler | undefined
}

/**
 * Craft's "select text, then Link": a picker that turns the selected text
 * into `[[Note|text]]` or `[text](url)`. Opened by ⌘K, by the Mac selection
 * bubble (Link, plus Ask AI when the note allows it), and by the iPhone
 * toolbar's link button while text is selected. A popover under the
 * selection on Mac, a sheet on iPhone; both list notes the way the `[[` menu
 * does, with their type and folder. Mounted as a NoteEditor child.
 */
export function LinkPicker({
  dateFormat,
  aiEnabled,
  onOpenAi,
  onPeekLink,
}: LinkPickerProps): ReactElement | null {
  const peekRef = useRef(onPeekLink)
  peekRef.current = onPeekLink
  const editor = useEditor<EditorExtension>()
  const touch = isTouchEditorSurface()
  const [picking, setPicking] = useState<SelectionLinkRange | null>(null)
  const [query, setQuery] = useState('')
  const [selected, setSelected] = useState<SelectionLinkRange | null>(null)

  useExtension(
    useMemo(
      () =>
        union(
          definePlugin(
            new Plugin({
              view: (view) => {
                registerLinkPickerOpener(view, () => {
                  const range = selectionLinkRange(view.state)
                  if (range === null) {
                    return false
                  }
                  setQuery(range.text)
                  setPicking(range)
                  return true
                })
                const untrackForceClick = trackForceClick(view, () => peekRef.current)
                return {
                  destroy: () => {
                    unregisterLinkPickerOpener(view)
                    untrackForceClick()
                  },
                }
              },
            }),
          ),
          defineUpdateHandler((view) => {
            const next = selectionLinkRange(view.state)
            setSelected((previous) =>
              previous?.from === next?.from && previous?.to === next?.to ? previous : next,
            )
          }),
        ),
      [],
    ),
  )
  useKeymap(
    useMemo(
      () => ({
        [LINK_SELECTION_BINDING]: (_state, _dispatch, view) =>
          view !== undefined && openLinkPicker(view),
        [LINK_WORD_BINDING]: (_state, _dispatch, view) =>
          view !== undefined && openLinkPickerOnWord(view),
      }),
      [],
    ),
    { priority: Priority.high },
  )

  const choices = useLinkChoices(picking === null ? null : query, dateFormat)
  const url = picking === null ? null : urlFromQuery(query)

  const close = (): void => {
    setPicking(null)
    editor.focus()
  }
  // The document can move under an open picker (an agent's write, a sync):
  // link only if the range still holds the text the user selected.
  const liveRange = (): SelectionLinkRange | null => {
    if (picking === null || picking.to > editor.state.doc.content.size) {
      return null
    }
    const text = editor.state.doc.textBetween(picking.from, picking.to)
    return text === picking.text ? picking : null
  }
  // ⌥ takes in the next word, so "Northwind" grows to "Northwind Labs"
  // without leaving the picker. A query the user already retyped stays theirs.
  const takeNextWord = (): void => {
    const range = liveRange()
    const to = range === null ? null : nextWordEnd(editor.state, range.to)
    if (range === null || to === null) {
      return
    }
    const next = { from: range.from, to, text: editor.state.doc.textBetween(range.from, to) }
    const { state } = editor.view
    editor.view.dispatch(state.tr.setSelection(TextSelection.create(state.doc, next.from, next.to)))
    setPicking(next)
    if (query === range.text) {
      setQuery(next.text)
    }
  }
  const pickNote = (insertText: string): void => {
    const range = liveRange()
    close()
    if (range !== null) {
      linkRangeToNote(editor.view, range, insertText)
    }
  }
  const pickUrl = (href: string): void => {
    const range = liveRange()
    close()
    if (range !== null) {
      const { state } = editor.view
      editor.view.dispatch(
        state.tr.setSelection(TextSelection.create(state.doc, range.from, range.to)),
      )
      editor.commands.insertLink({ href })
    }
  }

  if (picking !== null) {
    return touch ? (
      <LinkPickerSheet
        query={query}
        onQueryChange={setQuery}
        url={url}
        choices={choices}
        onPickNote={pickNote}
        onPickUrl={pickUrl}
        onClose={close}
      />
    ) : (
      <LinkPickerPopover
        range={picking}
        query={query}
        onQueryChange={setQuery}
        url={url}
        choices={choices}
        onPickNote={pickNote}
        onPickUrl={pickUrl}
        onTakeNextWord={takeNextWord}
        onClose={close}
      />
    )
  }
  if (touch || selected === null) {
    return null
  }
  return (
    <SelectionBubble
      key={`${selected.from}:${selected.to}`}
      range={selected}
      aiEnabled={aiEnabled}
      onLink={() => openLinkPicker(editor.view)}
      onOpenAi={onOpenAi}
    />
  )
}

/** The note the query would make: the query as a title, unless a URL or already a match. */
function newNoteTitle(
  query: string,
  url: string | null,
  choices: readonly LinkChoice[],
): string | null {
  const title = wikiLinkSafe(query.replaceAll('\\', ' ')).trim()
  if (url !== null || title === '') {
    return null
  }
  const key = foldKey(title)
  return choices.some((choice) => foldKey(choice.row.label) === key) ? null : title
}

/** Notes for the picker's query, verified to resolve, with type and folder. */
function useLinkChoices(query: string | null, dateFormat: DateFormat): readonly LinkChoice[] {
  const [choices, setChoices] = useState<readonly LinkChoice[]>([])
  useEffect(() => {
    if (query === null) {
      return
    }
    let live = true
    void (async () => {
      // No date phrases here: "next friday" is a way to type a day, not
      // something selected text gets linked to.
      const { suggestions } = await suggestWikiLinkTargets(query.trim(), 8)
      const badges = await suggestionTypeBadges(suggestions)
      if (live) {
        setChoices(
          suggestions.map((suggestion) => ({
            insertText: suggestion.insertText,
            row: notePickerRow(suggestion, badges, dateFormat),
          })),
        )
      }
    })().catch((error: unknown) => {
      console.error('link picker suggestions failed:', error)
      if (live) {
        setChoices([])
      }
    })
    return () => {
      live = false
    }
  }, [query, dateFormat])
  return choices
}

interface PickerBodyProps {
  readonly query: string
  readonly onQueryChange: (query: string) => void
  readonly url: string | null
  readonly choices: readonly LinkChoice[]
  readonly onPickNote: (insertText: string) => void
  readonly onPickUrl: (href: string) => void
  readonly onClose: () => void
}

/** Mac: a popover under the selection, a filter field over the rows. */
function LinkPickerPopover({
  range,
  query,
  onQueryChange,
  url,
  choices,
  onPickNote,
  onPickUrl,
  onTakeNextWord,
  onClose,
}: PickerBodyProps & {
  readonly range: SelectionLinkRange
  readonly onTakeNextWord: () => void
}): ReactElement {
  const editor = useEditor<EditorExtension>()
  // ⌥ pressed and let go on its own (not as part of ⌥← or ⌥⌫ in the field).
  const altAlone = useRef(false)
  const anchor = useMemo(
    () => getVirtualElementFromRange(editor.view, { from: range.from, to: range.to }),
    [editor, range.from, range.to],
  )
  const newNote = newNoteTitle(query, url, choices)
  return (
    <Popover
      open
      onOpenChange={(open) => {
        if (!open) {
          onClose()
        }
      }}
    >
      <PopoverContent
        anchor={anchor}
        side="bottom"
        align="start"
        sideOffset={6}
        finalFocus={false}
        data-testid="link-picker"
        className="w-[min(22rem,calc(100vw-1.5rem))] gap-0 p-0"
        onKeyDownCapture={(event) => {
          altAlone.current = event.key === 'Alt'
        }}
        onKeyUpCapture={(event) => {
          if (event.key === 'Alt' && altAlone.current) {
            onTakeNextWord()
          }
          altAlone.current = false
        }}
      >
        <div className="flex items-center gap-2 px-3 pt-2.5 text-xs text-text-muted">
          <span className="min-w-0 flex-1 truncate">Link “{range.text}” to</span>
          <ShortcutKeys binding="Alt" ghost />
          <span className="shrink-0">next word</span>
        </div>
        <Command shouldFilter={false} loop className="bg-transparent">
          <CommandInput
            autoFocus
            aria-label="Link to"
            placeholder={PLACEHOLDER}
            value={query}
            onValueChange={onQueryChange}
            onFocus={(event) => event.currentTarget.select()}
            // The rows' glyph slot is wider than a bare icon: start the typed
            // text where the row labels start.
            className="pl-3!"
          />
          <CommandList className="max-h-80">
            {url !== null ? (
              <CommandItem value={`url:${url}`} onSelect={() => onPickUrl(url)}>
                <PickerRowContent kind="url" label="Link to web page" detail={url} />
              </CommandItem>
            ) : null}
            {choices.map((choice) => (
              <CommandItem
                key={choice.insertText}
                value={`note:${choice.insertText}`}
                onSelect={() => onPickNote(choice.insertText)}
              >
                <PickerRowContent
                  kind={choice.row.kind}
                  badge={choice.row.badge}
                  label={choice.row.label}
                  detail={choice.row.detail}
                />
              </CommandItem>
            ))}
            {newNote !== null ? (
              <CommandItem value={`new:${newNote}`} onSelect={() => onPickNote(newNote)}>
                <PickerRowContent
                  kind="create"
                  label={`New note “${newNote}”`}
                  detail={undefined}
                />
              </CommandItem>
            ) : null}
            <CommandEmpty>No notes found</CommandEmpty>
          </CommandList>
        </Command>
      </PopoverContent>
    </Popover>
  )
}

/** iPhone: a sheet with the search field on top and 44pt rows under it. */
function LinkPickerSheet({
  query,
  onQueryChange,
  url,
  choices,
  onPickNote,
  onPickUrl,
  onClose,
}: PickerBodyProps): ReactElement {
  const newNote = newNoteTitle(query, url, choices)
  return (
    <Drawer
      open
      onOpenChange={(open) => {
        if (!open) {
          onClose()
        }
      }}
    >
      <DrawerContent aria-label="Link" data-testid="link-picker">
        <DrawerTitle>Link</DrawerTitle>
        <DrawerBody className="gap-3 px-4">
          <SearchInput
            autoFocus
            aria-label="Link to"
            placeholder={PLACEHOLDER}
            value={query}
            onValueChange={onQueryChange}
            onFocus={(event) => event.currentTarget.select()}
          />
          <div role="listbox" aria-label="Link to" className="flex flex-col gap-0.5">
            {url !== null ? (
              <SheetRow onPick={() => onPickUrl(url)}>
                <PickerRowContent kind="url" label="Link to web page" detail={url} />
              </SheetRow>
            ) : null}
            {choices.map((choice) => (
              <SheetRow key={choice.insertText} onPick={() => onPickNote(choice.insertText)}>
                <PickerRowContent
                  kind={choice.row.kind}
                  badge={choice.row.badge}
                  label={choice.row.label}
                  detail={choice.row.detail}
                />
              </SheetRow>
            ))}
            {newNote !== null ? (
              <SheetRow onPick={() => onPickNote(newNote)}>
                <PickerRowContent
                  kind="create"
                  label={`New note “${newNote}”`}
                  detail={undefined}
                />
              </SheetRow>
            ) : null}
            {url === null && choices.length === 0 && newNote === null ? (
              <p className="px-3 py-6 text-center text-sm text-text-muted">No notes found</p>
            ) : null}
          </div>
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}

/** One 44pt option of the iPhone sheet. */
function SheetRow({ onPick, children }: { onPick: () => void; children: ReactNode }): ReactElement {
  return (
    <button
      type="button"
      role="option"
      aria-selected={false}
      className="flex min-h-11 w-full items-center gap-3 rounded-xl px-3 py-2 text-left active:bg-surface-hover"
      onClick={() => {
        haptic('action')
        onPick()
      }}
    >
      {children}
    </button>
  )
}

/** The glyph and two lines every Link-picker row shares with the `[[` menu. */
function PickerRowContent({
  kind,
  badge,
  label,
  detail,
}: {
  kind: NotePickerRowKind
  badge?: NoteTypeBadge | undefined
  label: string
  detail: string | undefined
}): ReactElement {
  return (
    <>
      <span aria-hidden className="flex w-5 shrink-0 justify-center">
        <NotePickerIcon kind={kind} badge={badge} />
      </span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-sm text-text">{label}</span>
        {detail !== undefined ? (
          <span className="truncate text-xs text-text-secondary">{detail}</span>
        ) : null}
      </span>
    </>
  )
}
