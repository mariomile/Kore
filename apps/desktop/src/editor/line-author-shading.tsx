import { useEffect, useMemo, useRef, useState, type ReactElement } from 'react'
import { definePlugin } from '@prosekit/core'
import { docToMarkdown } from '@meowdown/core'
import { useEditor, useExtension } from '@meowdown/react'
import { gitBlame, lineAuthors, type AgentInk, type InkedSitting } from '@kore/core'
import { UndoSittingDialog } from '@/components/activity/undo-sitting-dialog'
import { useAgentInk } from '@/hooks/use-agent-ink'
import { keepAgentRuns } from '@/lib/agent-ink-kept'
import { formatTimeOfDay } from '@/lib/dates'
import { useSettings } from '@/providers/settings-provider'
import {
  LINE_AUTHORS_DOC_CHANGED,
  LINE_AUTHORS_READY,
  createLineAuthorsPlugin,
  setLineAuthors,
  type LineAuthorsInput,
  type LineInk,
} from './line-authors-plugin'
import { whenEditorMounted } from './when-editor-mounted'

/** Quiet time after the last edit before blaming again. */
const REBLAME_AFTER_EDIT_MS = 2000
/** The backup commits on its own cadence; look again this often while shown. */
const REBLAME_EVERY_MS = 60_000

interface LineAuthorShadingProps {
  /** The "who wrote each line" setting: tint every block by its author. */
  enabled: boolean
  path: string
  generation: number | null
  /** The note's exact frontmatter bytes; blamed with the body so lines match the file. */
  header: string
}

/**
 * Who wrote the note's blocks (Plan 33, A3), from the backup history: the
 * tint of the `editorLineAuthors` setting, and agent ink (the marks on
 * lines an agent run wrote that nobody kept yet). Mounted as a NoteEditor
 * child: blames the shown text on open, after edits settle, and every
 * minute, and hands the authors to `line-authors-plugin`. Nothing runs for
 * a note with neither: no setting and no inked agent run touching it. A
 * vault without backup, or a failed blame, simply shows nothing.
 */
export function LineAuthorShading(props: LineAuthorShadingProps): ReactElement | null {
  const ink = useAgentInk()
  return (props.enabled || ink.paths.has(props.path)) && props.generation !== null ? (
    <Shading {...props} generation={props.generation} ink={ink} />
  ) : null
}

function Shading({
  enabled,
  path,
  generation,
  header,
  ink,
}: LineAuthorShadingProps & { generation: number; ink: AgentInk }): ReactElement | null {
  const editor = useEditor()
  useExtension(useMemo(() => definePlugin(createLineAuthorsPlugin()), []))
  const [undoing, setUndoing] = useState<InkedSitting | null>(null)
  const timeFormat = useSettings().settings.timeFormat
  const lineInk = useMemo<LineInk | null>(
    () =>
      ink.sittings.length === 0
        ? null
        : {
            byCommit: ink.byCommit,
            whyByCommit: ink.whyByCommit,
            onKeep: (sitting) => keepAgentRuns([sitting.id]),
            onUndo: setUndoing,
            timeOf: (ms) => formatTimeOfDay(new Date(ms), timeFormat),
          },
    [ink, timeFormat],
  )
  // What the last blame said, so a kept run or the setting redraws the
  // marks without blaming again.
  const blamed = useRef<Pick<LineAuthorsInput, 'body' | 'authors'> | null>(null)
  const show = useRef({ shade: enabled, ink: lineInk })
  show.current = { shade: enabled, ink: lineInk }
  useEffect(() => {
    if (blamed.current !== null && editor.mounted) {
      setLineAuthors(editor.view, { ...blamed.current, shade: enabled, ink: lineInk })
    }
  }, [editor, enabled, lineInk])

  useEffect(() => {
    let cancelled = false
    let timer: ReturnType<typeof setTimeout> | null = null
    // One blame in flight at a time: a request made while one runs is folded
    // into a single rerun once it lands, with the text as it is then.
    let inFlight = false
    let again = false
    let dom: HTMLElement | null = null
    const headerLines = header.split('\n').length - 1

    const blame = (): void => {
      if (cancelled || !editor.mounted) {
        return
      }
      if (inFlight) {
        again = true
        return
      }
      inFlight = true
      const view = editor.view
      const body = docToMarkdown(view.state.doc)
      void gitBlame(path, header + body, generation)
        .then((result) => {
          if (!cancelled && !again) {
            const authors = lineAuthors(result, headerLines + body.split('\n').length)
            blamed.current = { body, authors: authors.slice(headerLines) }
            setLineAuthors(view, { ...blamed.current, ...show.current })
          }
        })
        .catch(() => {
          if (!cancelled && !again) {
            blamed.current = null
            setLineAuthors(view, null)
          }
        })
        .finally(() => {
          inFlight = false
          if (again) {
            again = false
            blame()
          }
        })
    }
    const schedule = (): void => {
      if (timer !== null) {
        clearTimeout(timer)
      }
      timer = setTimeout(blame, REBLAME_AFTER_EDIT_MS)
    }
    // A plugin already in the view (path or header changed) blames now; a
    // fresh one says so with LINE_AUTHORS_READY once it is installed.
    const cancelMount = whenEditorMounted(editor, () => {
      dom = editor.view.dom
      dom.addEventListener(LINE_AUTHORS_READY, blame)
      dom.addEventListener(LINE_AUTHORS_DOC_CHANGED, schedule)
      blame()
    })
    const interval = setInterval(blame, REBLAME_EVERY_MS)
    return () => {
      cancelled = true
      cancelMount()
      clearInterval(interval)
      if (timer !== null) {
        clearTimeout(timer)
      }
      dom?.removeEventListener(LINE_AUTHORS_READY, blame)
      dom?.removeEventListener(LINE_AUTHORS_DOC_CHANGED, schedule)
      if (editor.mounted) {
        setLineAuthors(editor.view, null)
      }
    }
  }, [editor, path, generation, header])

  return undoing === null ? null : (
    <UndoSittingDialog
      sittings={[undoing]}
      authorName={undoing.author.name}
      generation={generation}
      onClose={() => setUndoing(null)}
    />
  )
}
