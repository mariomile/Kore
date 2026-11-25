import { useCallback, useState } from 'react'
import {
  aiProvider,
  aiProviderRequiresApiKey,
  chatGptAccessToken,
  chatGptModels,
  checkCliAgentProvider,
  CLAUDE_CLI_DEFAULT_MODEL,
  CODEX_CLI_DEFAULT_MODEL,
  CURSOR_CLI_DEFAULT_MODEL,
  isCliAgentProvider,
  errorMessage,
  isHttpBaseUrl,
  normalizeOpenAICompatibleBaseUrl,
  signInWithChatGpt,
  validateApiKey,
} from '@kore/core'
import { chatGptSignInBrowser } from '@/lib/chatgpt-sign-in-browser'
import { providerFetch } from '@/lib/provider-fetch'
import type { NewAiProvider } from '@/hooks/use-ai-providers'

/** The binary each subscription engine needs on PATH, for error copy. */
const CLI_BINARY_NAMES: Record<string, string> = {
  'claude-cli': 'claude',
  'codex-cli': 'codex',
  'cursor-cli': 'cursor-agent',
}

/** The per-engine "no model chosen at setup" sentinel. */
const CLI_DEFAULT_MODELS: Record<string, string> = {
  'claude-cli': CLAUDE_CLI_DEFAULT_MODEL,
  'codex-cli': CODEX_CLI_DEFAULT_MODEL,
  'cursor-cli': CURSOR_CLI_DEFAULT_MODEL,
}

interface UseAddAiProviderSubmitOptions {
  /** Persists the new provider (keychain + settings); rejects on failure. */
  onAdd: (draft: NewAiProvider) => Promise<void>
  /** Called after a successful add (close the dialog or sheet). */
  onDone: () => void
}

export interface UseAddAiProviderSubmitValue {
  /** Terminal failure from validation or persistence, shown inline. */
  submitError: string | null
  /**
   * The provider couldn't be reached to verify the key; the next submit
   * saves it unverified (the submit control should say so).
   */
  unverified: boolean
  /** Clear the save-anyway downgrade — the key or provider changed. */
  resetUnverified: () => void
  /** Verify the draft's key against its provider, then persist it. */
  submit: (draft: NewAiProvider) => Promise<void>
}

/**
 * The add-AI-provider submit flow, shared by the desktop dialog and the
 * mobile sheet (Plan 23 — the Plan 22 one-hook-two-shells pattern): verify
 * the key with a live probe first; a rejected key shows inline and stores
 * nothing, an unreachable provider downgrades the next submit to an explicit
 * "save anyway" instead of hard-blocking on connectivity, and a persistence
 * failure surfaces inline with the typed key intact so the user can retry.
 */
export function useAddAiProviderSubmit({
  onAdd,
  onDone,
}: UseAddAiProviderSubmitOptions): UseAddAiProviderSubmitValue {
  const [submitError, setSubmitError] = useState<string | null>(null)
  const [unverified, setUnverified] = useState(false)

  const resetUnverified = useCallback(() => {
    setUnverified(false)
  }, [])

  const submit = useCallback(
    async (draft: NewAiProvider): Promise<void> => {
      setSubmitError(null)
      const apiKey = draft.apiKey.trim()
      const requiresApiKey = aiProviderRequiresApiKey(draft.provider)
      const provider = aiProvider(draft.provider)
      const baseUrl =
        draft.provider === 'openai-compatible'
          ? normalizeOpenAICompatibleBaseUrl(draft.baseUrl ?? '')
          : undefined
      if (requiresApiKey && apiKey === '') {
        setSubmitError('Enter an API key.')
        return
      }
      if (
        draft.provider === 'openai-compatible' &&
        (baseUrl === undefined || !isHttpBaseUrl(baseUrl))
      ) {
        setSubmitError('Enter an http(s) endpoint URL.')
        return
      }
      if (draft.provider === 'chatgpt') {
        // The plan proves itself by signing in; the entry keeps the model
        // asked for when the plan offers it, else the plan's first model.
        try {
          await signInWithChatGpt(chatGptSignInBrowser(), providerFetch)
          const accessToken = await chatGptAccessToken(providerFetch)
          const models = accessToken === null ? [] : await chatGptModels(accessToken, providerFetch)
          const model = models.includes(draft.model) ? draft.model : (models[0] ?? draft.model)
          await onAdd({ ...draft, apiKey: '', model })
          onDone()
        } catch (error: unknown) {
          setSubmitError(errorMessage(error))
        }
        return
      }
      if (isCliAgentProvider(draft.provider)) {
        // No key to validate — the requirement is a runnable local binary
        // (which carries its own sign-in for subscription billing).
        const binary = CLI_BINARY_NAMES[draft.provider] ?? draft.provider
        try {
          await checkCliAgentProvider(draft.provider)
          // Connecting a subscription never picks a model — the entry stores
          // the CLI's own default and the chat model selector decides per
          // conversation.
          await onAdd({
            ...draft,
            apiKey: '',
            model: CLI_DEFAULT_MODELS[draft.provider] ?? CLAUDE_CLI_DEFAULT_MODEL,
          })
          onDone()
        } catch (error: unknown) {
          setSubmitError(
            `${provider.label} needs the \`${binary}\` CLI — install it and sign in, then retry. (${errorMessage(error)})`,
          )
        }
        return
      }
      try {
        if (!unverified) {
          const validation = await validateApiKey(
            { provider: draft.provider, apiKey, baseUrl },
            providerFetch,
          )
          if (validation === 'invalid') {
            setSubmitError(
              draft.provider === 'openai-compatible' && apiKey === ''
                ? `${provider.label} endpoint requires an API key.`
                : `${provider.label} rejected this API key.`,
            )
            return
          }
          if (validation === 'unreachable') {
            setUnverified(true)
            return
          }
        }
        await onAdd({ ...draft, apiKey, baseUrl })
        onDone()
      } catch (error: unknown) {
        setSubmitError(errorMessage(error))
      }
    },
    [unverified, onAdd, onDone],
  )

  return { submitError, unverified, resetUnverified, submit }
}
