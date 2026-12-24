import type { ReactElement } from 'react'
import { GROK_PATH, OPENAI_PATH } from '@kore/core/cloud/agent-brands'
import { siClaude } from 'simple-icons'
import { ArrowRight } from '@/components/icons'
import { BrandMark } from './provider-brands'

const KORE_MARK = new URL('../kore-mark.png', import.meta.url).href
const AI_PATHS = [siClaude.path, OPENAI_PATH, GROK_PATH] as const

/**
 * The one picture that tells the two AI pages apart: on AI in Kore the
 * models flow into Kore (they answer inside it); on Connect Agents Kore flows
 * out to them (they read and write your memory from their own apps).
 */
export function AiDirectionHero({ into }: { into: 'kore' | 'others' }): ReactElement {
  const models = (
    <span className="flex -space-x-2">
      {AI_PATHS.map((path) => (
        <span
          key={path}
          className="flex size-9 items-center justify-center rounded-full bg-surface-active text-text ring-2 ring-surface"
        >
          <BrandMark path={path} className="size-4.5" />
        </span>
      ))}
    </span>
  )
  const kore = (
    <span className="flex size-9 items-center justify-center rounded-full bg-surface-active ring-2 ring-surface">
      <img src={KORE_MARK} alt="" className="h-4 w-auto invert dark:invert-0" />
    </span>
  )
  return (
    <div aria-hidden className="flex items-center gap-3">
      {into === 'kore' ? models : kore}
      <ArrowRight className="size-4 text-text-muted" />
      {into === 'kore' ? kore : models}
    </div>
  )
}

/** The pages that open with the picture, and which way it points. */
export function settingsGroupHero(id: string): ReactElement | null {
  if (id === 'ai') {
    return <AiDirectionHero into="kore" />
  }
  return id === 'agents' ? <AiDirectionHero into="others" /> : null
}
