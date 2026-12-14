import { useLayoutEffect, useRef, type ReactElement } from 'react'
import { useEditor } from '@meowdown/react'
import { NotePropertiesHeader } from '@/components/notes/note-properties-header'
import { cn } from '@/lib/utils'
import {
  applyMembershipParagraphCss,
  clearMembershipParagraphCss,
} from './tag-membership-paragraph'
import { applyNoteTitleCss, clearNoteTitleCss, findNoteTitle } from './note-title-placement'
import { whenEditorMounted } from './when-editor-mounted'

interface EditorNotePropertiesProps {
  /** Graph-relative path of the note whose typed fields are shown. */
  path: string
  /** The same content gutter used by the note editor. */
  className?: string
}

/**
 * Places a typed note's properties between its leading H1 and body without
 * moving the H1 out of the Markdown editor. The slot stays outside
 * ProseMirror's document DOM, while measured title and slot heights reserve
 * exactly the space it occupies inside the page flow.
 */
export function EditorNoteProperties({ path, className }: EditorNotePropertiesProps): ReactElement {
  const editor = useEditor()
  const slotRef = useRef<HTMLDivElement>(null)

  useLayoutEffect(() => {
    const slot = slotRef.current
    if (slot === null) return
    const slotElement = slot

    let resizeObserver: ResizeObserver | null = null
    let mutationObserver: MutationObserver | null = null
    let root: HTMLElement | null = null
    let host: HTMLElement | null = null
    /**
     * Where the editor last made room for the fields: under `title`, or above
     * the body of a note with no title line (`title: null`). `null` while the
     * note shows no fields.
     */
    let arrangement: { title: HTMLElement | null } | null = null

    function clearPlacement(): void {
      arrangement = null
      clearMembershipParagraphCss(host)
      clearNoteTitleCss(host)
      // Forced toggles, not `remove`: this runs per keystroke on a note
      // without properties, and `remove` rewrites the class attribute even
      // when the class is already absent.
      root?.classList.toggle('kore-editor-has-properties', false)
      root?.classList.toggle('kore-editor-properties-top', false)
      root?.style.removeProperty('--kore-note-properties-space')
      host?.classList.toggle('kore-note-properties-host', false)
      slotElement.style.removeProperty('top')
      if (slotElement.dataset.positioned !== undefined) {
        delete slotElement.dataset.positioned
      }
    }

    /**
     * Make room for the fields: under the title, or above the body of a note
     * with no title line. It reads no layout, so it runs as soon as the
     * document changes: a name drawn a task after the note opened takes the
     * body to its place at once, and whatever measures the editor next (the
     * caret, in that same task) finds the body where it stays.
     */
    function arrange(): void {
      if (root === null || host === null) return
      // The title may sit behind blank lines (a blank line after the
      // frontmatter, the way Obsidian writes notes, parses as an empty
      // paragraph), and a note may have no H1 at all (its name is the file
      // name). Either way a typed note still shows its fields: below the
      // title when there is one, at the top of the body when there is not.
      const title = findNoteTitle(root)
      const properties = slotElement.querySelector<HTMLElement>(
        ':scope > [aria-label="Properties"]',
      )
      // A title-less note with nothing to show keeps no slot: "Add a type"
      // is offered beside a title, never above an arbitrary first line.
      const bare = properties?.hasAttribute('data-bare-properties') ?? false
      if (properties === null || (title === null && bare)) {
        clearPlacement()
        return
      }

      arrangement = { title }
      // `toggle` with a force leaves the attribute alone when the class is
      // already right; `add` rewrites it and queues a mutation record for
      // every observer of the editor. This runs on every keystroke.
      root.classList.toggle('kore-editor-properties-top', title === null)
      if (title === null) {
        clearNoteTitleCss(host)
      } else {
        applyNoteTitleCss(host, root, title)
      }
      host.classList.toggle('kore-note-properties-host', true)
      root.classList.toggle('kore-editor-has-properties', true)
      applyMembershipParagraphCss(host, root, title)
    }

    /** Put the fields in the room {@link arrange} made, sized to them. */
    function place(): void {
      if (root === null || host === null || arrangement === null) return
      // A hidden tab's editor has no boxes: measuring it would write zeros
      // that the next show then has to lay out and correct.
      if (slotElement.getClientRects().length === 0) return

      const { title } = arrangement
      const hostRect = host.getBoundingClientRect()
      const space = slotElement.getBoundingClientRect().height
      let top: number
      if (title === null) {
        top = root.getBoundingClientRect().top - hostRect.top
      } else {
        const titleRect = title.getBoundingClientRect()
        const appliedSpace =
          Number.parseFloat(root.style.getPropertyValue('--kore-note-properties-space')) || 0
        const titleMargin = Math.max(
          0,
          (Number.parseFloat(getComputedStyle(title).marginBottom) || 0) - appliedSpace,
        )
        top = titleRect.bottom - hostRect.top + titleMargin
      }

      // Write only what moved: each inline-style write restyles the editor,
      // and this runs after every structural edit.
      setStyleIfChanged(root, '--kore-note-properties-space', `${space}px`)
      setStyleIfChanged(slotElement, 'top', `${top}px`)
      if (slotElement.dataset.positioned !== 'true') {
        slotElement.dataset.positioned = 'true'
      }
    }

    // Edits mutate the document many times per frame (a keystroke, a paste,
    // a collaborator's batch). Placing once per frame, in the frame's
    // animation callback, reads a layout the frame needs anyway instead of
    // forcing one per mutation record.
    let placeFrame: number | null = null
    function schedulePlace(): void {
      if (placeFrame !== null) return
      placeFrame = requestAnimationFrame(() => {
        placeFrame = null
        place()
      })
    }

    const cancelMount = whenEditorMounted(editor, () => {
      root = editor.view.dom
      host = slotElement.closest<HTMLElement>('.meowdown')
      if (host === null) return

      // Resizes place in the next frame, like mutations: placing inside the
      // observer callback moves the title it observes, and the browser then
      // lays the whole editor out again in the same frame (the
      // "ResizeObserver loop" error on every window, sidebar or panel resize).
      resizeObserver = new ResizeObserver(schedulePlace)
      resizeObserver.observe(slotElement)

      // Watch the title element for size changes, re-pointing the watch only
      // when an edit replaced it: a fresh `observe` always reports once, so
      // re-observing on every mutation placed twice per keystroke.
      let observedTitle = findNoteTitle(root)
      if (observedTitle !== null) resizeObserver.observe(observedTitle)

      mutationObserver = new MutationObserver(() => {
        arrange()
        const title = root === null ? null : findNoteTitle(root)
        if (title !== observedTitle) {
          if (observedTitle !== null) resizeObserver?.unobserve(observedTitle)
          if (title !== null) resizeObserver?.observe(title)
          observedTitle = title
        }
        schedulePlace()
      })
      mutationObserver.observe(root, { childList: true, subtree: true })
      // A header that turns bare, or back, changes where the fields go.
      mutationObserver.observe(slotElement, {
        childList: true,
        subtree: true,
        attributeFilter: ['data-bare-properties'],
      })
      // TEMPORARY probe flags (never merged)
      const probe = (window as unknown as { __probeFlags?: string }).__probeFlags ?? ''
      if (probe.includes('skip')) return
      arrange()
      if (probe.includes('defer')) schedulePlace()
      else place()
    })

    return () => {
      cancelMount()
      if (placeFrame !== null) cancelAnimationFrame(placeFrame)
      resizeObserver?.disconnect()
      mutationObserver?.disconnect()
      clearPlacement()
    }
  }, [editor])

  return (
    <div ref={slotRef} className={cn('kore-note-properties-slot', className)}>
      <NotePropertiesHeader path={path} />
    </div>
  )
}

function setStyleIfChanged(element: HTMLElement, property: string, value: string): void {
  if (element.style.getPropertyValue(property) !== value) {
    element.style.setProperty(property, value)
  }
}
