import { useMemo, type ReactElement } from 'react'
import { definePlugin } from '@prosekit/core'
import { useExtension } from '@meowdown/react'
import { useFocusMode } from '@/lib/focus-mode'
import { createFocusModePlugin } from './focus-mode-plugin'

function FocusModePlugin(): null {
  useExtension(useMemo(() => definePlugin(createFocusModePlugin()), []))
  return null
}

/**
 * Focus mode's part inside a note editor (a NoteEditor child): the plugin is
 * mounted only while focus mode is on, so the editor pays nothing otherwise.
 */
export function FocusModeEditor(): ReactElement | null {
  const { active } = useFocusMode()
  return active ? <FocusModePlugin /> : null
}
