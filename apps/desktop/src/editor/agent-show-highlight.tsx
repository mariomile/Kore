import { useEffect, useMemo } from 'react'
import { definePlugin } from '@prosekit/core'
import { useEditor, useExtension } from '@meowdown/react'
import { agentShowStore, useAgentShownIn } from '@/lib/agent-presence'
import { createAgentShowController } from './agent-show-plugin'
import { whenEditorMounted } from './when-editor-mounted'

/**
 * A NoteEditor child: the passages an agent is showing the user in this
 * note, lit until they type here or press Esc (leaving the note puts them
 * away too: {@link AgentShowNavigator}). Its plugin
 * is always mounted and holds nothing until an agent shows something.
 */
export function AgentShowHighlight({ path }: { path: string }): null {
  const controller = useMemo(() => createAgentShowController(), [])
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

  return null
}
