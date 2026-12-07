import { useEffect, useRef, useState, type ReactElement } from 'react'
import { CHAT_SYSTEM_PROMPT_MAX_LENGTH, normalizeChatSystemPrompt } from '@kore/core'
import { Check, Pencil } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { Textarea } from '@/components/ui/textarea'
import { useSettings } from '@/providers/settings-provider'
import { SettingsField } from './field'
import { SettingsSection } from './section'

/**
 * Settings → AI in Kore → How it works: the one rule that is not a choice
 * (the chat changes notes directly, one Undo away, and never private ones),
 * then the instructions sent with every chat turn.
 */
export function AiChatSection(): ReactElement {
  const { settings, updateSettings } = useSettings()
  const [draft, setDraft] = useState(settings.chatSystemPrompt)
  const [dirty, setDirty] = useState(false)
  const draftRef = useRef(draft)
  const dirtyRef = useRef(dirty)
  const updateSettingsRef = useRef(updateSettings)
  const currentDraft = dirty ? draft : settings.chatSystemPrompt

  const saveDraft = () => {
    if (!dirtyRef.current) {
      return
    }
    const normalized = normalizeChatSystemPrompt(draftRef.current)
    draftRef.current = normalized
    dirtyRef.current = false
    setDraft(normalized)
    setDirty(false)
    updateSettings({ chatSystemPrompt: normalized })
  }

  const resetToDefault = () => {
    draftRef.current = ''
    dirtyRef.current = false
    setDraft('')
    setDirty(false)
    updateSettings({ chatSystemPrompt: '' })
  }

  useEffect(() => {
    updateSettingsRef.current = updateSettings
  }, [updateSettings])

  useEffect(
    () => () => {
      if (dirtyRef.current) {
        dirtyRef.current = false
        updateSettingsRef.current({
          chatSystemPrompt: normalizeChatSystemPrompt(draftRef.current),
        })
      }
    },
    [],
  )

  return (
    <SettingsSection id="ai-chat">
      <div className="flex min-h-14 items-center gap-3 px-4 py-2">
        <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface text-text-secondary">
          <Pencil aria-hidden className="size-4" />
        </span>
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="text-sm font-medium text-text">Changes notes for you</span>
          <span className="text-xs text-text-muted">
            Directly, with an Undo in the chat. Private notes stay off limits.
          </span>
        </span>
        <span className="inline-flex h-6 shrink-0 items-center gap-1 rounded-full bg-success-soft px-2 text-xs font-medium text-success">
          <Check aria-hidden className="size-3.5" />
          Always on
        </span>
      </div>
      <SettingsField
        legend="Instructions"
        description={`Sent with every AI chat (up to ${CHAT_SYSTEM_PROMPT_MAX_LENGTH.toLocaleString()} characters). Kore’s note-search, citation, and privacy rules still apply.`}
      >
        <Textarea
          aria-label="Instructions"
          value={currentDraft}
          onChange={(event) => {
            const nextDraft = event.target.value
            draftRef.current = nextDraft
            dirtyRef.current = true
            setDraft(nextDraft)
            setDirty(true)
          }}
          onBlur={saveDraft}
          maxLength={CHAT_SYSTEM_PROMPT_MAX_LENGTH}
          rows={6}
          placeholder="Be concise. Challenge my assumptions and ask clarifying questions."
          className="mt-3 min-h-28 resize-y text-sm"
        />
        <div className="mt-2 flex justify-end">
          <Button
            type="button"
            variant="ghost"
            size="sm"
            disabled={normalizeChatSystemPrompt(currentDraft) === ''}
            onClick={resetToDefault}
          >
            Use default
          </Button>
        </div>
      </SettingsField>
    </SettingsSection>
  )
}
