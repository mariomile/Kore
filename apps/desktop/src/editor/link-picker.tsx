import { useEffect, useMemo, useState, type ReactElement } from 'react'
import { Priority, getVirtualElementFromRange, type EditorExtension } from '@meowdown/core'
import { useEditor, useExtension, useKeymap } from '@meowdown/react'
import { defineUpdateHandler, definePlugin, union } from '@prosekit/core'
import { Plugin, TextSelection } from '@prosekit/pm/state'
import { suggestWikiLinkTargets, type DateFormat, type NoteTypeBadge } from '@kore/core'
import { Link, Sparkles } from '@/components/icons'
import { Button } from '@/components/ui/button'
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
import { cn } from '@/lib/utils'
import {
  NotePickerIcon,
  notePickerRow,
  suggestionTypeBadges,
  type NotePickerRow,
  type NotePickerRowKind,
} from './note-picker-row'
import {
  linkRangeToNote,
  openLinkPicker,
  registerLinkPickerOpener,
  selectionLinkRange,
  unregisterLinkPickerOpener,
  urlFromQuery,
  type SelectionLinkRange,
} from './link-selection'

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
}: LinkPickerProps): ReactElement | null {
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
                return { destroy: () => unregisterLinkPickerOpener(view) }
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
  onClose,
}: PickerBodyProps & { readonly range: SelectionLinkRange }): ReactElement {
  const editor = useEditor<EditorExtension>()
  const anchor = useMemo(
    () => getVirtualElementFromRange(editor.view, { from: range.from, to: range.to }),
    [editor, range.from, range.to],
  )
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
      >
        <Command shouldFilter={false} loop className="bg-transparent">
          <CommandInput
            autoFocus
            aria-label="Link to"
            placeholder={PLACEHOLDER}
            value={query}
            onValueChange={onQueryChange}
            onFocus={(event) => event.currentTarget.select()}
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
  const rowClass =
    'flex min-h-11 w-full items-center gap-3 rounded-xl px-3 py-2 text-left active:bg-surface-hover'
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
              <button
                type="button"
                role="option"
                aria-selected={false}
                className={rowClass}
                onClick={() => {
                  haptic('action')
                  onPickUrl(url)
                }}
              >
                <PickerRowContent kind="url" label="Link to web page" detail={url} />
              </button>
            ) : null}
            {choices.map((choice) => (
              <button
                key={choice.insertText}
                type="button"
                role="option"
                aria-selected={false}
                className={rowClass}
                onClick={() => {
                  haptic('action')
                  onPickNote(choice.insertText)
                }}
              >
                <PickerRowContent
                  kind={choice.row.kind}
                  badge={choice.row.badge}
                  label={choice.row.label}
                  detail={choice.row.detail}
                />
              </button>
            ))}
            {url === null && choices.length === 0 ? (
              <p className="px-3 py-6 text-center text-sm text-text-muted">No notes found</p>
            ) : null}
          </div>
        </DrawerBody>
      </DrawerContent>
    </Drawer>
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

/**
 * Mac: the round pill under a text selection (Craft's selection bar, in the
 * block toolbar's shape). It replaces meowdown's lone AI button, so linking
 * and AI share one place. Shown a beat after the selection settles, like the
 * button it replaces, so a drag-select does not flicker it.
 */
function SelectionBubble({
  range,
  aiEnabled,
  onLink,
  onOpenAi,
}: {
  range: SelectionLinkRange
  aiEnabled: boolean
  onLink: () => void
  onOpenAi: () => void
}): ReactElement | null {
  const editor = useEditor<EditorExtension>()
  // Keyed by the range, so a new selection remounts this and waits again.
  const [visible, setVisible] = useState(false)
  useEffect(() => {
    const timer = setTimeout(() => setVisible(true), 250)
    return () => clearTimeout(timer)
  }, [])
  const anchor = useMemo(
    () => getVirtualElementFromRange(editor.view, { from: range.to, to: range.to }),
    [editor, range.to],
  )
  if (!visible) {
    return null
  }
  return (
    <Popover open onOpenChange={() => {}}>
      <PopoverContent
        anchor={anchor}
        side="bottom"
        sideOffset={6}
        initialFocus={false}
        finalFocus={false}
        data-testid="selection-bubble"
        className={cn(
          'w-auto flex-row gap-0.5 rounded-full border border-border bg-popover p-1 shadow-pop ring-0',
        )}
      >
        <Button
          type="button"
          variant="ghost"
          size="icon-sm"
          aria-label="Link"
          title="Link (⌘K)"
          onPointerDown={(event) => event.preventDefault()}
          onClick={onLink}
        >
          <Link aria-hidden className="size-4" />
        </Button>
        {aiEnabled ? (
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            aria-label="Ask AI"
            title="Ask AI (⌘⇧J)"
            onPointerDown={(event) => event.preventDefault()}
            onClick={onOpenAi}
          >
            <Sparkles aria-hidden className="size-4 text-accent" />
          </Button>
        ) : null}
      </PopoverContent>
    </Popover>
  )
}
