import { useState, type ReactElement } from 'react'
import {
  AI_PROVIDERS,
  DEFAULT_OPENAI_COMPATIBLE_BASE_URL,
  aiProvider,
  aiProviderIdSchema,
  aiProviderRequiresApiKey,
  isPlainHttpRemoteBaseUrl,
  type AiProviderId,
} from '@kore/core'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { Input } from '@/components/ui/input'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import { useAddAiProviderSubmit } from '@/hooks/use-add-ai-provider-submit'
import { AiProviderConsent } from '@/mobile/ai-provider-consent'
import type { NewAiProvider } from '@/hooks/use-ai-providers'

interface AddAiProviderDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Persists the new provider (keychain + settings); rejects on failure. */
  onAdd: (draft: NewAiProvider) => Promise<void>
}

const FIELD_LABEL_CLASS = 'text-xs font-medium text-text-secondary'

/**
 * The mobile "Add AI provider" bottom sheet — desktop's dialog as a Drawer
 * (the {@link ConnectGithubDrawer} form idiom: labeled fields, shadcn
 * Selects) over the same {@link useAddAiProviderSubmit} flow: verify key →
 * inline rejection / save-anyway downgrade → persist. Hosted providers use
 * the curated model list; OpenAI-compatible endpoints expose free-form
 * endpoint and model inputs. The sheet body mounts per open cycle, so a
 * dismissed half-typed key never leaks into the next open.
 */
export function AddAiProviderDrawer({
  open,
  onOpenChange,
  onAdd,
}: AddAiProviderDrawerProps): ReactElement {
  return (
    <Drawer open={open} onOpenChange={onOpenChange}>
      <DrawerContent aria-label="Add AI provider">
        {open ? <AddAiProviderSheet onAdd={onAdd} onClose={() => onOpenChange(false)} /> : null}
      </DrawerContent>
    </Drawer>
  )
}

// Providers that need a local binary can't run on the phone.
const MOBILE_PROVIDERS = AI_PROVIDERS.filter((candidate) => candidate.desktopOnly !== true)
const FIRST_MOBILE_PROVIDER = MOBILE_PROVIDERS[0] ?? AI_PROVIDERS[0]

/** The sheet body — separate so each open starts a fresh draft. */
function AddAiProviderSheet({
  onAdd,
  onClose,
}: {
  onAdd: (draft: NewAiProvider) => Promise<void>
  onClose: () => void
}): ReactElement {
  const [providerId, setProviderId] = useState<AiProviderId>(FIRST_MOBILE_PROVIDER.id)
  const [model, setModel] = useState(FIRST_MOBILE_PROVIDER.models[0].id)
  const [baseUrl, setBaseUrl] = useState('')
  const [apiKey, setApiKey] = useState('')
  const [isDefault, setIsDefault] = useState(false)
  const [consented, setConsented] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  const { submitError, unverified, resetUnverified, submit } = useAddAiProviderSubmit({
    onAdd,
    onDone: onClose,
  })
  const provider = aiProvider(providerId)
  const isOpenAICompatible = provider.id === 'openai-compatible'
  const apiKeyRequired = aiProviderRequiresApiKey(provider.id)
  const isChatGptPlan = provider.id === 'chatgpt'

  const submitDraft = async (): Promise<void> => {
    setSubmitting(true)
    try {
      await submit({ provider: providerId, model, baseUrl, apiKey, isDefault })
    } finally {
      setSubmitting(false)
    }
  }

  const submitDisabled =
    submitting ||
    !consented ||
    model.trim() === '' ||
    (apiKeyRequired && apiKey.trim() === '') ||
    (isOpenAICompatible && baseUrl.trim() === '')

  return (
    <>
      <DrawerTitle>Add AI provider</DrawerTitle>
      <DrawerBody>
        <p className="text-sm text-text-muted">
          {isChatGptPlan
            ? 'Your ChatGPT sign-in is stored in this device’s keychain, never in your vault, and never leaves this iPhone.'
            : 'The API key is stored in this device’s keychain, never in your vault — add it on each device you chat from.'}
        </p>

        <div className="flex flex-col gap-1">
          <span className={FIELD_LABEL_CLASS}>Provider</span>
          <Select
            value={provider.id}
            items={MOBILE_PROVIDERS.map((candidate) => ({
              value: candidate.id,
              label: candidate.label,
            }))}
            onValueChange={(value) => {
              const next = aiProvider(aiProviderIdSchema.parse(value))
              setProviderId(next.id)
              setModel(next.models[0].id)
              setBaseUrl(next.id === 'openai-compatible' ? DEFAULT_OPENAI_COMPATIBLE_BASE_URL : '')
              setConsented(false)
              resetUnverified()
            }}
          >
            <SelectTrigger aria-label="Provider" className="w-full">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {MOBILE_PROVIDERS.map((candidate) => (
                <SelectItem key={candidate.id} value={candidate.id}>
                  {candidate.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>

        <div className="flex flex-col gap-1">
          <span className={FIELD_LABEL_CLASS}>Default model</span>
          {isOpenAICompatible ? (
            <Input
              aria-label="Default model"
              autoComplete="off"
              spellCheck={false}
              value={model}
              onChange={(event) => {
                setModel(event.target.value)
                resetUnverified()
              }}
            />
          ) : (
            <Select
              value={model}
              items={provider.models.map((candidate) => ({
                value: candidate.id,
                label: candidate.label,
              }))}
              onValueChange={(value) => {
                setModel(value ?? '')
                resetUnverified()
              }}
            >
              <SelectTrigger aria-label="Default model" className="w-full">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {provider.models.map((candidate) => (
                  <SelectItem key={candidate.id} value={candidate.id}>
                    {candidate.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        </div>

        {isOpenAICompatible ? (
          <label className="flex flex-col gap-1">
            <span className={FIELD_LABEL_CLASS}>Endpoint base URL</span>
            <Input
              type="url"
              placeholder={DEFAULT_OPENAI_COMPATIBLE_BASE_URL}
              autoComplete="off"
              spellCheck={false}
              value={baseUrl}
              onChange={(event) => {
                setBaseUrl(event.target.value)
                resetUnverified()
              }}
            />
            {isPlainHttpRemoteBaseUrl(baseUrl) ? (
              <InlineAlert tone="warning">
                This endpoint uses plain http, so the API key and note content are visible to the
                network in transit.
              </InlineAlert>
            ) : null}
          </label>
        ) : null}

        {isChatGptPlan ? (
          <p className="text-sm text-text-muted">
            Opens OpenAI’s sign-in page in Kore. Chat then bills your ChatGPT Plus or Pro plan.
          </p>
        ) : (
          <label className="flex flex-col gap-1">
            <span className={FIELD_LABEL_CLASS}>
              {apiKeyRequired ? 'API key' : 'API key (optional)'}
            </span>
            <Input
              type="password"
              placeholder={provider.keyPlaceholder}
              autoComplete="off"
              spellCheck={false}
              value={apiKey}
              onChange={(event) => {
                setApiKey(event.target.value)
                resetUnverified()
              }}
            />
          </label>
        )}

        <AiProviderConsent
          provider={provider}
          consented={consented}
          onConsentedChange={setConsented}
        />

        <label className="flex items-center gap-2 py-1">
          <input
            type="checkbox"
            className="accent-accent"
            checked={isDefault}
            onChange={(event) => setIsDefault(event.target.checked)}
          />
          <span className="text-sm text-text">Use as the default provider</span>
        </label>

        {submitError !== null ? <InlineAlert tone="error">{submitError}</InlineAlert> : null}
        {unverified ? (
          <InlineAlert tone="warning">
            Couldn’t reach {provider.label} to verify the key. Submit again to save it unverified.
          </InlineAlert>
        ) : null}
        <Button disabled={submitDisabled} onClick={() => void submitDraft()}>
          {isChatGptPlan ? 'Sign in with ChatGPT' : unverified ? 'Save anyway' : 'Add provider'}
        </Button>
      </DrawerBody>
    </>
  )
}
