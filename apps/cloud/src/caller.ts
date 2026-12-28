import type { CallTrace } from './call-trace'
import type { Operation } from './operations'
import type { OwnWrites } from './own-writes'

/**
 * Who is calling: the owner (the Kore app or CLI holding the owner key) or
 * one named agent the owner approved at the consent page. Every write is
 * stored with its agent's name, so the app's Activity can attribute it.
 */
export interface Caller {
  /** The agent's name as approved; null for the owner. */
  agent: string | null
  /** The id of the OAuth grant it calls with; absent for the owner. */
  connection?: string
  /** Whether this caller may write. Read-only agents only see read tools. */
  canWrite: boolean
  /**
   * The reason this tool call gave for its write (`why`), stored with it so
   * the app can answer "why did the agent change this?". Absent outside a
   * write call.
   */
  why?: string | null
  /** The write call being made, which leaves a receipt with its write. Absent outside a write call. */
  operation?: Operation
  /** What the calls of the same batch wrote so far, which each write adds to. Absent outside a batch. */
  ownWrites?: OwnWrites
}

/** Who is calling a tool, and the call being answered. */
export interface ToolCaller extends Caller {
  readonly trace: CallTrace
}

export const OWNER: Caller = { agent: null, canWrite: true }

/** Longest agent name kept on a grant and on each write. */
export const MAX_AGENT_NAME = 60

/** Longest `why` kept on a write. */
export const MAX_WHY = 280

/** A write's `why` as stored: one line, trimmed, capped; null when blank or not text. */
export function cleanWhy(value: unknown): string | null {
  if (typeof value !== 'string') {
    return null
  }
  const cleaned = value.replaceAll(/\s+/g, ' ').trim().slice(0, MAX_WHY)
  return cleaned === '' ? null : cleaned
}

/** One line, trimmed and capped, without the invisible characters that could disguise it. */
function oneLineName(name: string): string {
  return name
    .replaceAll(/\p{Cf}/gu, '')
    .replaceAll(/\s+/g, ' ')
    .trim()
    .slice(0, MAX_AGENT_NAME)
}

/** An agent name as it gives it or as typed at consent; empty falls back. */
export function cleanAgentName(name: string, fallback: string): string {
  return oneLineName(name) || oneLineName(fallback) || 'Agent'
}

/** The agent a device names for a write it pushes; null, the owner, when it names none. */
export function cleanAuthor(author: string | undefined): string | null {
  return oneLineName(author ?? '') || null
}

/** The id of the grant an access token belongs to: the provider makes tokens as `user:grant:secret`. */
export function connectionOf(request: Request): string | undefined {
  const [, grant, secret] = request.headers.get('authorization')?.split(':') ?? []
  return secret === undefined ? undefined : grant
}

/** The caller an OAuth grant's props describe; anything malformed reads as read-only. */
export function callerFromProps(props: unknown, connection?: string): Caller {
  const { agent, access } = (props ?? {}) as { agent?: unknown; access?: unknown }
  return {
    agent: typeof agent === 'string' && agent !== '' ? agent : 'Agent',
    canWrite: access === 'write',
    ...(connection === undefined ? {} : { connection }),
  }
}
