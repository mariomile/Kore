import {
  CYBER_BRAIN_TRANSIT_KINDS,
  collapseOneLine,
  findCyberBrainSecret,
  formatCyberBrainRunRecord,
  formatCyberBrainTransit,
  matchMemoryExclusion,
  parseMemoryExclusions,
  type CyberBrainTransitKind,
} from '@kore/core/cyber-brain/format'
import { noteInVault, pathInVault } from '@kore/core/cyber-brain/vault-path'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import type { Caller } from './caller'
import type { LogEntry } from './log-entries'
import { commitCall } from './operations'
import { guardSource } from './note-guard'
import type { NoteStore, WritePrecondition, WriteRequest } from './store'
import { ToolError } from './tool-error'

export const WRITE_ATTEMPTS = 3

/** Where a cyber-brain keeps its system files and its episodes (SPEC 2, 3.1). */
export interface CyberBrainPaths {
  readonly system: string
  readonly episodes: string
}

function safePath(paths: Record<string, unknown>, key: string): string | null {
  const value = paths[key]
  return typeof value === 'string' ? pathInVault(value) : null
}

/**
 * The cyber-brain folders when `AGENTS.md` declares `cyber_brain:`, or null
 * when the vault does not use cyber-brain.
 */
export async function cyberBrainPaths(store: NoteStore): Promise<CyberBrainPaths | null> {
  const contract = await store.get('AGENTS.md')
  if (contract === null) {
    return null
  }
  const parsed = parseFrontmatter(splitFrontmatter(contract.source).raw)
  if (parsed.warning !== undefined || parsed.data.private) {
    return null
  }
  const version = parsed.data['cyber_brain']
  if (
    (typeof version !== 'string' && typeof version !== 'number') ||
    String(version).trim() === ''
  ) {
    return null
  }
  const raw = parsed.data['paths']
  const paths =
    raw !== null && typeof raw === 'object' && !Array.isArray(raw)
      ? (raw as Record<string, unknown>)
      : {}
  const system = safePath(paths, 'system') ?? 'System'
  return { system, episodes: safePath(paths, 'episodes') ?? `${system}/memory/episodes` }
}

/** The cyber-brain system folder (`System` by default), or null without cyber-brain. */
export async function cyberBrainSystemPath(store: NoteStore): Promise<string | null> {
  return (await cyberBrainPaths(store))?.system ?? null
}

export function agentSlug(name: string | null): string {
  if (name === null) {
    return 'kore-cloud'
  }
  const slug = name
    .toLowerCase()
    .normalize('NFKD')
    .replaceAll(/[^a-z0-9]+/g, '-')
    .replaceAll(/^-+|-+$/g, '')
    .slice(0, 40)
  return slug === '' ? 'kore-cloud' : slug
}

export interface CyberBrainRememberArgs {
  readonly text: string
  readonly source: string
  readonly kind?: string
  readonly target?: string
  readonly replaces?: string
  readonly since?: string
}

/** A memory write's time stamps, taken once so every line of one call agrees. */
export interface Clock {
  readonly iso: string
  readonly today: string
  readonly month: string
}

export function clock(): Clock {
  const iso = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z')
  return { iso, today: iso.slice(0, 10), month: iso.slice(0, 7) }
}

/** Checks text against the secret patterns and active exclusions (SPEC 5.2, 5.3). */
export type MemoryGuard = (payload: string) => void

/** A guard over the vault's exclusions, read once for every item of one call. */
export async function memoryGuard(store: NoteStore, system: string): Promise<MemoryGuard> {
  const exclusionsNote = await store.get(`${system}/memory/exclusions.md`)
  const exclusions =
    exclusionsNote === null
      ? []
      : parseMemoryExclusions(splitFrontmatter(exclusionsNote.source).body)
  return (payload) => {
    const secret = findCyberBrainSecret(payload)
    if (secret !== null) {
      throw new ToolError(
        `Refused: looks like a secret (${secret}). Secrets are never stored in memory.`,
        'PERMISSION',
      )
    }
    const matched = matchMemoryExclusion(payload, exclusions)
    if (matched !== null) {
      throw new ToolError(
        `Refused: matches exclusion "${matched.topic}" in ${system}/memory/exclusions.md.`,
        'PERMISSION',
      )
    }
  }
}

export async function requirePaths(store: NoteStore): Promise<CyberBrainPaths> {
  const paths = await cyberBrainPaths(store)
  if (paths === null) {
    throw new ToolError(
      'This vault has no cyber-brain contract (`cyber_brain:` in AGENTS.md).',
      'NOT_FOUND',
    )
  }
  return paths
}

/** The agent's transit file for today (SPEC 4.2). */
export function transitPath(system: string, caller: Caller, today: string): string {
  return `${system}/memory/inbox/${agentSlug(caller.agent)}/${today}.md`
}

/** What a memory may name in place of a path: no note yet, or a block of the identity. */
const NOT_A_PATH = /^(?:\?|NOW|SOUL|USER)$/

/** The note a memory names, by its path in the vault; refused when it is not in there. */
export function targetInVault(target: string): string {
  const written = collapseOneLine(target)
  const path = NOT_A_PATH.test(written) ? written : noteInVault(written)
  if (path === null) {
    throw new ToolError(
      `"${target}" is not a note of this vault: give its path from the vault folder`,
    )
  }
  return path
}

/** Validate one memory item and format its transit line (SPEC 4.2). */
function transitEntry(
  args: CyberBrainRememberArgs,
  today: string,
  guard: MemoryGuard,
): { entry: string; kind: CyberBrainTransitKind; since: string } {
  const rawKind = args.kind ?? 'fact'
  if (!CYBER_BRAIN_TRANSIT_KINDS.includes(rawKind as CyberBrainTransitKind)) {
    throw new ToolError(`\`kind\` must be one of ${CYBER_BRAIN_TRANSIT_KINDS.join(', ')}`)
  }
  const kind = rawKind as CyberBrainTransitKind
  if (args.since !== undefined && !/^\d{4}-\d{2}-\d{2}$/.test(args.since)) {
    throw new ToolError('`since` must be YYYY-MM-DD')
  }
  const target = args.target === undefined ? undefined : targetInVault(args.target)
  guard(`${args.text} ${args.source} ${args.replaces ?? ''} ${args.target ?? ''}`)
  const since = args.since ?? today
  const entry = formatCyberBrainTransit({
    kind,
    text: args.text,
    ...(target !== undefined ? { target } : {}),
    source: args.source,
    since,
    ...(args.replaces !== undefined ? { replaces: args.replaces } : {}),
  })
  return { entry, kind, since }
}

/** What {@link transitWrite} asks of a commit; `write` is null when the file holds every entry already. */
export interface TransitWrite {
  readonly precondition: WritePrecondition
  readonly write: WriteRequest | null
}

/** The write that adds `entries` to the agent's transit file for today, on the text as it is now. */
export async function transitWrite(
  store: NoteStore,
  path: string,
  entries: readonly string[],
  today: string,
  caller: Caller,
): Promise<TransitWrite> {
  const current = await store.get(path)
  const existing = current?.source ?? `# Transit ${today}\n`
  const baseVersion = current?.version ?? 0
  const precondition = { path, version: baseVersion }
  const lines = existing.split(/\r?\n/)
  const fresh = entries.filter((entry) => !lines.includes(entry))
  if (fresh.length === 0) {
    return { precondition, write: null }
  }
  const source = `${existing.replace(/\s*$/, '\n')}${fresh.map((entry) => `${entry}\n`).join('')}`
  guardSource(source)
  return { precondition, write: { path, source, baseVersion, author: caller.agent } }
}

/** One run by `caller`, as the record to add to this month's run log (SPEC 4.5). */
export function runEntry(
  system: string,
  now: Clock,
  caller: Caller,
  run: Omit<Parameters<typeof formatCyberBrainRunRecord>[0], 'iso' | 'agent'>,
): LogEntry {
  return {
    path: `${system}/runs/${now.month}.md`,
    header: `---\ndescription: Run log for ${now.month}, one record per agent run with the exact lines written.\nsensitivity: personal\n---\n# Runs ${now.month}\n`,
    record: formatCyberBrainRunRecord({ iso: now.iso, agent: agentSlug(caller.agent), ...run }),
    author: caller.agent,
  }
}

/** Queue one cyber-brain memory item into transit + run record in Kore Cloud. */
export async function queueCyberBrainMemory(
  store: NoteStore,
  args: CyberBrainRememberArgs,
  caller: Caller,
): Promise<{ path: string; queued: true; since: string }> {
  const { system } = await requirePaths(store)
  const now = clock()
  const item = transitEntry(args, now.today, await memoryGuard(store, system))
  const path = transitPath(system, caller, now.today)
  const run = runEntry(system, now, caller, {
    skill: 'remember',
    summary: `queued ${item.kind}: ${collapseOneLine(args.text).slice(0, 120)}`,
    writes: [`${path} | (none) | ${item.entry}`],
  })
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    const { precondition, write } = await transitWrite(store, path, [item.entry], now.today, caller)
    const queued = { path, queued: true as const, since: item.since }
    const done = await commitCall(
      store,
      caller,
      { preconditions: [precondition], writes: write === null ? [] : [write], logs: [run] },
      { path, previousRevision: precondition.version, result: queued },
    )
    if (done) {
      return queued
    }
  }
  throw new ToolError(`${path} kept changing while writing. Try again.`, 'CONTENDED')
}
