import type { ReactElement } from 'react'
import { siClaude, siCursor, siGooglegemini, siOpenrouter } from 'simple-icons'
import { Plug } from '@/components/icons'
import type { AiProviderId } from '@kore/core'
import { GROK_PATH, OPENAI_PATH } from '@kore/core/cloud/agent-brands'
import { cn } from '@/lib/utils'

/**
 * The provider surface, organized the way people think about it: first the
 * brand (Claude, OpenAI, …), then how to connect to it (subscription through
 * its coding CLI, or an API key). Each mode maps onto one of the flat
 * provider ids the settings document already stores, so this is a pure UI
 * regrouping — nothing persisted changes shape.
 */

/** One way to connect a brand, mapped to a stored provider id. */
export interface ProviderConnectionMode {
  provider: AiProviderId
  /** The segmented-control label: "Subscription" / "API key" / "Endpoint". */
  label: string
  /** One line under the switcher explaining what this mode uses. */
  description: string
  /**
   * Form values this mode starts from when the stored id alone doesn't say
   * enough — the Grok brand rides the OpenAI-compatible machinery with the
   * xAI endpoint pre-filled.
   */
  seed?: { baseUrl: string; model: string } | undefined
}

export interface ProviderBrand {
  id: string
  name: string
  /** 24×24 SVG path drawn with currentColor; null renders the generic plug. */
  path: string | null
  modes: ProviderConnectionMode[]
}

/** The xAI endpoint the Grok brand pre-fills (and is recognized by). */
export const XAI_BASE_URL = 'https://api.x.ai/v1'

export const PROVIDER_BRANDS: ProviderBrand[] = [
  {
    id: 'claude',
    name: 'Claude',
    path: siClaude.path,
    modes: [
      {
        provider: 'claude-cli',
        label: 'Subscription',
        description: 'Runs through the installed Claude Code CLI and bills your Claude plan.',
      },
      {
        provider: 'anthropic',
        label: 'API key',
        description: 'Calls the Anthropic API directly with your key.',
      },
    ],
  },
  {
    id: 'openai',
    name: 'OpenAI',
    path: OPENAI_PATH,
    modes: [
      {
        provider: 'codex-cli',
        label: 'Subscription',
        description: 'Runs through the installed Codex CLI and bills your ChatGPT plan.',
      },
      {
        provider: 'chatgpt',
        label: 'ChatGPT plan',
        description:
          'Sign in with your ChatGPT account. Chat bills your Plus or Pro plan, no key or CLI.',
      },
      {
        provider: 'openai',
        label: 'API key',
        description: 'Calls the OpenAI API directly with your key.',
      },
    ],
  },
  {
    id: 'gemini',
    name: 'Gemini',
    path: siGooglegemini.path,
    modes: [
      {
        provider: 'google',
        label: 'API key',
        description: 'Calls the Gemini API with a Google AI Studio key.',
      },
    ],
  },
  {
    id: 'grok',
    name: 'Grok',
    path: GROK_PATH,
    modes: [
      {
        // xAI's API is OpenAI-compatible, so Grok rides the existing custom
        // endpoint machinery with the endpoint pre-filled — key in the OS
        // keychain, models by id. (The community Grok CLI is deliberately
        // not integrated: it auto-approves an unsandboxed shell in headless
        // mode, which the vault's privacy rules cannot fence.)
        provider: 'openai-compatible',
        label: 'API key',
        description: 'Calls the xAI API (api.x.ai) with your key.',
        seed: { baseUrl: XAI_BASE_URL, model: 'grok-4-latest' },
      },
    ],
  },
  {
    id: 'cursor',
    name: 'Cursor',
    path: siCursor.path,
    modes: [
      {
        provider: 'cursor-cli',
        label: 'Subscription',
        description:
          'Runs through the installed Cursor CLI (cursor-agent) and bills your Cursor plan. Read-only: it grounds answers in your notes but never edits them.',
      },
    ],
  },
  {
    id: 'openrouter',
    name: 'OpenRouter',
    path: siOpenrouter.path,
    modes: [
      {
        provider: 'openrouter',
        label: 'API key',
        description: 'One key for many models through OpenRouter.',
      },
    ],
  },
  {
    id: 'custom',
    name: 'Custom',
    path: null,
    modes: [
      {
        provider: 'openai-compatible',
        label: 'Endpoint',
        description: 'Any OpenAI-compatible server — local (Ollama, LM Studio) or remote.',
      },
    ],
  },
]

/**
 * The brand a stored provider entry belongs to (for logos on rows). An
 * OpenAI-compatible entry is ambiguous — the Grok brand claims it only when
 * its endpoint is xAI's; anything else is the generic custom endpoint.
 */
export function brandForProvider(
  provider: AiProviderId,
  baseUrl?: string,
): ProviderBrand | undefined {
  if (provider === 'openai-compatible') {
    const isXai = baseUrl !== undefined && baseUrl.includes('api.x.ai')
    return PROVIDER_BRANDS.find((brand) => brand.id === (isXai ? 'grok' : 'custom'))
  }
  return PROVIDER_BRANDS.find((brand) => brand.modes.some((mode) => mode.provider === provider))
}

/** A brand mark: monochrome, riding currentColor so every theme works. */
export function ProviderLogo({
  brand,
  className,
}: {
  brand: ProviderBrand
  className?: string
}): ReactElement {
  return <BrandMark path={brand.path} className={className} />
}

/** A 24×24 brand path drawn with currentColor; null renders the generic plug. */
export function BrandMark({
  path,
  className,
}: {
  path: string | null
  className?: string | undefined
}): ReactElement {
  if (path === null) {
    return <Plug aria-hidden className={cn('size-5', className)} />
  }
  return (
    <svg aria-hidden viewBox="0 0 24 24" fill="currentColor" className={cn('size-5', className)}>
      <path d={path} />
    </svg>
  )
}

/** The bordered tile a settings row shows its brand mark in. */
export function BrandTile({ path }: { path: string | null }): ReactElement {
  return (
    <span className="flex size-8 flex-none items-center justify-center rounded-lg border border-border bg-surface-sunken text-text">
      <BrandMark path={path} className="size-4.5" />
    </span>
  )
}
