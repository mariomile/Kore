import { useEffect, useMemo } from 'react'
import { definePlugin } from '@prosekit/core'
import { useEditor, useExtension } from '@meowdown/react'
import { agentShowStore, useAgentShownIn } from '@/lib/agent-presence'
import { createAgentShowController } from './agent-show-plugin'
import { whenEditorMounted } from './when-editor-mounted'

/**
 * A NoteEditor child: the passages an agent is showing the user in this
 * note, lit until they type here, press Esc, or leave the note. Its plugin
 * is always mounted and holds nothing until an agent shows something.
 */
export function AgentShowHighlight({ path }: { path: string }): null {
  const controller = useMemo(createAgentShowController, [])
  useExtension(useMemo(() => definePlugin(controller.plugin), [controller]))
  const editor = useEditor()
  const shown = useAgentShownIn(path)

  useEffect(() => {
    if (shown === null) {
      return
    }
    const mark = {
      id: shown.id,
      agent: shown.agent,
      passages: shown.passages,
      onDismiss: () => agentShowStore.dismiss(shown.id),
    }
    const cancel = whenEditorMounted(editor, () => controller.set(editor.view, mark))
    return () => {
      cancel()
      if (editor.mounted) {
        controller.set(editor.view, null)
      }
    }
  }, [controller, editor, shown])

  useEffect(() => holdNote(path), [path])
  return null
}

/** Editors showing each note now (a note can be open in two panes). */
const holders = new Map<string, number>()

/**
 * Leaving the note puts the highlight away, so coming back later finds the
 * page as the user left it. Checked a tick after the editor goes, so a
 * remount of the same note (StrictMode, a pane move) keeps it.
 */
function holdNote(path: string): () => void {
  holders.set(path, (holders.get(path) ?? 0) + 1)
  return () => {
    holders.set(path, (holders.get(path) ?? 1) - 1)
    setTimeout(() => {
      const current = agentShowStore.shownIn(path)
      if ((holders.get(path) ?? 0) === 0 && current !== null) {
        agentShowStore.dismiss(current.id)
      }
    }, 0)
  }
}
