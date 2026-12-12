import { useMemo, useRef, useState, type ReactElement } from 'react'
import { Priority } from '@meowdown/core'
import { definePlugin } from '@prosekit/core'
import { Plugin } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { useExtension, useKeymap } from '@meowdown/react'
import type { WikiSuggestion } from '@kore/core'
import { ArrowUturnRight } from '@/components/icons'
import {
  Command,
  CommandDialog,
  CommandEmpty,
  CommandGroup,
  CommandInput,
  CommandItem,
  CommandList,
} from '@/components/ui/command'
import { useWikiSuggestions } from '@/hooks/use-wiki-suggestions'
import { trackBranchDragOut } from './branch-drag-out'
import { branchAt, moveBranch, type MoveDestination } from './move-branch'
import {
  hasMoveBranch,
  MOVE_BRANCH_BINDING,
  openMoveBranch,
  registerMoveBranchOpener,
  unregisterMoveBranchOpener,
} from './move-branch-opener'

/** Whether the block at `pos` can be moved from this editor (the block menu's check). */
export function canMoveBranch(view: EditorView, pos?: number): boolean {
  return hasMoveBranch(view) && branchAt(view.state, pos) !== null
}

interface MoveBranchProps {
  readonly notePath: string
  /** How links name this note; null (an untitled note) leaves the move off. */
  readonly linkTarget: string | null
  readonly generation: number | null
  /** Opens a note, for the confirmation's "Open". */
  readonly openNote?: ((path: string) => void) | undefined
}

interface PickerState {
  readonly view: EditorView
  readonly pos: number | undefined
}

/**
 * ⌘⇧M (Plan 33 C2): move the caret's branch to the end of a picked note. The
 * picker searches note titles; the move itself is `moveBranch`. Mounted as a
 * NoteEditor child.
 */
export function MoveBranch({
  notePath,
  linkTarget,
  generation,
  openNote,
}: MoveBranchProps): ReactElement | null {
  const [picker, setPicker] = useState<PickerState | null>(null)
  const [query, setQuery] = useState('')
  const noteRef = useRef({ notePath, linkTarget, generation, openNote })
  noteRef.current = { notePath, linkTarget, generation, openNote }

  useExtension(
    useMemo(
      () =>
        definePlugin(
          new Plugin({
            view: (view) => {
              // Only a note with a link target (so its block links can follow)
              // moves blocks, and only a block that heads a branch.
              const canMove = (pos?: number): boolean => {
                const { linkTarget, generation } = noteRef.current
                return (
                  linkTarget !== null && generation !== null && branchAt(view.state, pos) !== null
                )
              }
              registerMoveBranchOpener(view, (pos) => {
                if (!canMove(pos)) {
                  return false
                }
                setQuery('')
                setPicker({ view, pos })
                return true
              })
              // A block lifted by its grip can be dropped outside the note
              // (a day in the sidebar or the Details calendar).
              const untrack = trackBranchDragOut(view, (pos) => {
                const { notePath, linkTarget, generation, openNote } = noteRef.current
                if (linkTarget === null || generation === null || !canMove(pos)) {
                  return null
                }
                return (destination) =>
                  moveBranch({
                    view,
                    notePath,
                    sourceTarget: linkTarget,
                    destination,
                    generation,
                    pos,
                    open: openNote === undefined ? undefined : () => openNote(destination.path),
                  })
              })
              return {
                destroy: () => {
                  unregisterMoveBranchOpener(view)
                  untrack()
                },
              }
            },
          }),
        ),
      [],
    ),
  )
  useKeymap(
    useMemo(
      () => ({
        [MOVE_BRANCH_BINDING]: (_state, _dispatch, view) =>
          view !== undefined && openMoveBranch(view),
      }),
      [],
    ),
    { priority: Priority.high },
  )

  const suggestions = useWikiSuggestions(picker === null ? null : query)
  const choices = suggestions.filter(
    (suggestion): suggestion is WikiSuggestion & { path: string } =>
      suggestion.path !== null && suggestion.path !== notePath,
  )

  if (picker === null) {
    return null
  }
  const close = (): void => {
    setPicker(null)
    picker.view.focus()
  }
  const pick = (choice: WikiSuggestion & { path: string }): void => {
    setPicker(null)
    if (linkTarget === null || generation === null) {
      return
    }
    const destination: MoveDestination = {
      path: choice.path,
      target: choice.target,
      title: choice.title,
    }
    picker.view.focus()
    void moveBranch({
      view: picker.view,
      notePath,
      sourceTarget: linkTarget,
      destination,
      generation,
      pos: picker.pos,
      open: openNote === undefined ? undefined : () => openNote(choice.path),
    })
  }

  return (
    <CommandDialog
      open
      onOpenChange={(open) => {
        if (!open) {
          close()
        }
      }}
      title="Move to note"
      description="Choose the note this block moves to"
    >
      <Command shouldFilter={false}>
        <CommandInput placeholder="Move to…" value={query} onValueChange={setQuery} />
        <CommandList>
          <CommandEmpty>No notes found</CommandEmpty>
          {choices.length > 0 ? (
            <CommandGroup>
              {choices.map((choice) => (
                <CommandItem key={choice.path} value={choice.path} onSelect={() => pick(choice)}>
                  <ArrowUturnRight aria-hidden className="text-text-muted" />
                  <span className="truncate">{choice.alias ?? choice.title}</span>
                </CommandItem>
              ))}
            </CommandGroup>
          ) : null}
        </CommandList>
      </Command>
    </CommandDialog>
  )
}
