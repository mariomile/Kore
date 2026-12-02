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
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import type { Caller } from './caller'
import type { NoteStore } from './store'

export const WRITE_ATTEMPTS = 3

function isSafeFolder(path: string): boolean {
  if (path === '' || path.startsWith('/') || path.includes('\\')) {
    return false
  }
  return path.split('/').every((segment) => segment !== '' && segment !== '.' && segment !== '..')
}

/** Where a cyber-brain keeps its system files and its episodes (SPEC 2, 3.1). */
export interface CyberBrainPaths {
  readonly system: string
  readonly episodes: string
}

function safePath(paths: Record<string, unknown>, key: string): string | null {
  const value = paths[key]
  if (typeof value !== 'string') return null
  const candidate = value.trim()
  return isSafeFolder(candidate) ? candidate : null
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

/** Create or append a line/block to `path` with optimistic concurrency retry. */
async function appendOrCreate(
  store: NoteStore,
  path: string,
  initial: string,
  append: (existing: string) => string,
  author: string | null,
  guardSource: (source: string) => void,
  refuse: (message: string) => never,
): Promise<void> {
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    const current = await store.get(path)
    const next = current === null ? append(initial) : append(current.source)
    guardSource(next)
    const outcome = await store.write({
      path,
      source: next,
      baseVersion: current?.version ?? 0,
      author,
    })
    if (outcome.status === 'ok') {
      return
    }
  }
  refuse(`${path} kept changing while writing. Try again.`)
}

export interface CyberBrainRememberArgs {
  readonly text: string
  readonly source: string
  readonly kind?: string
  readonly target?: string
  readonly replaces?: string
  readonly since?: string
}

export type Refuse = (message: string) => never
export type GuardSource = (source: string) => void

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
export async function memoryGuard(
  store: NoteStore,
  system: string,
  refuse: Refuse,
): Promise<MemoryGuard> {
  const exclusionsNote = await store.get(`${system}/memory/exclusions.md`)
  const exclusions =
    exclusionsNote === null
      ? []
      : parseMemoryExclusions(splitFrontmatter(exclusionsNote.source).body)
  return (payload) => {
    const secret = findCyberBrainSecret(payload)
    if (secret !== null) {
      refuse(`Refused: looks like a secret (${secret}). Secrets are never stored in memory.`)
    }
    const matched = matchMemoryExclusion(payload, exclusions)
    if (matched !== null) {
      refuse(`Refused: matches exclusion "${matched.topic}" in ${system}/memory/exclusions.md.`)
    }
  }
}

export async function requirePaths(store: NoteStore, refuse: Refuse): Promise<CyberBrainPaths> {
  const paths = await cyberBrainPaths(store)
  if (paths === null) {
    refuse('This vault has no cyber-brain contract (`cyber_brain:` in AGENTS.md).')
  }
  return paths
}

/** The agent's transit file for today (SPEC 4.2). */
export function transitPath(system: string, caller: Caller, today: string): string {
  return `${system}/memory/inbox/${agentSlug(caller.agent)}/${today}.md`
}

/** Validate one memory item and format its transit line (SPEC 4.2). */
function transitEntry(
  args: CyberBrainRememberArgs,
  today: string,
  guard: MemoryGuard,
  refuse: Refuse,
): { entry: string; kind: CyberBrainTransitKind; since: string } {
  const rawKind = args.kind ?? 'fact'
  if (!CYBER_BRAIN_TRANSIT_KINDS.includes(rawKind as CyberBrainTransitKind)) {
    refuse(`\`kind\` must be one of ${CYBER_BRAIN_TRANSIT_KINDS.join(', ')}`)
  }
  const kind = rawKind as CyberBrainTransitKind
  if (args.since !== undefined && !/^\d{4}-\d{2}-\d{2}$/.test(args.since)) {
    refuse('`since` must be YYYY-MM-DD')
  }
  guard(`${args.text} ${args.source} ${args.replaces ?? ''} ${args.target ?? ''}`)
  const since = args.since ?? today
  const entry = formatCyberBrainTransit({
    kind,
    text: args.text,
    ...(args.target !== undefined ? { target: args.target } : {}),
    source: args.source,
    since,
    ...(args.replaces !== undefined ? { replaces: args.replaces } : {}),
  })
  return { entry, kind, since }
}

/** Append transit lines to the agent's file for today, skipping lines already there. */
export async function appendTransit(
  store: NoteStore,
  path: string,
  entries: readonly string[],
  today: string,
  caller: Caller,
  guardSource: GuardSource,
  refuse: Refuse,
): Promise<void> {
  await appendOrCreate(
    store,
    path,
    `# Transit ${today}\n`,
    (existing) => {
      const lines = existing.split(/\r?\n/)
      const fresh = entries.filter((entry) => !lines.includes(entry))
      return fresh.length === 0
        ? existing
        : `${existing.replace(/\s*$/, '\n')}${fresh.map((entry) => `${entry}\n`).join('')}`
    },
    caller.agent,
    guardSource,
    refuse,
  )
}

/** The run log of a month and the record to append to it (SPEC 4.5). */
export function runWrite(
  system: string,
  now: Clock,
  record: string,
): { path: string; header: string; record: string } {
  return {
    path: `${system}/runs/${now.month}.md`,
    header: `---\ndescription: Run log for ${now.month}, one record per agent run with the exact lines written.\nsensitivity: personal\n---\n# Runs ${now.month}\n`,
    record,
  }
}

/**
 * Check the run log can take the record before any memory is written, so an
 * oversized or private run log fails cleanly with nothing written.
 */
export async function precheckRun(
  store: NoteStore,
  run: ReturnType<typeof runWrite>,
  guardSource: GuardSource,
): Promise<void> {
  const current = await store.get(run.path)
  guardSource(`${(current?.source ?? run.header).replace(/\s*$/, '\n')}\n${run.record}\n`)
}

/**
 * Append the run record. The memory is already written: a race or limit here
 * fails soft (`false`) rather than inviting a retry that would write it twice.
 */
export async function appendRun(
  store: NoteStore,
  run: ReturnType<typeof runWrite>,
  caller: Caller,
  guardSource: GuardSource,
  refuse: Refuse,
): Promise<boolean> {
  try {
    await appendOrCreate(
      store,
      run.path,
      run.header,
      (existing) => `${existing.replace(/\s*$/, '\n')}\n${run.record}\n`,
      caller.agent,
      guardSource,
      refuse,
    )
    return true
  } catch {
    return false
  }
}

/** Queue one cyber-brain memory item into transit + run record in Kore Cloud. */
export async function queueCyberBrainMemory(
  store: NoteStore,
  args: CyberBrainRememberArgs,
  caller: Caller,
  guardSource: GuardSource,
  refuse: Refuse,
): Promise<{ path: string; queued: true; since: string; runLogged: boolean }> {
  const { system } = await requirePaths(store, refuse)
  const now = clock()
  const item = transitEntry(args, now.today, await memoryGuard(store, system, refuse), refuse)
  const path = transitPath(system, caller, now.today)
  const run = runWrite(
    system,
    now,
    formatCyberBrainRunRecord({
      iso: now.iso,
      agent: agentSlug(caller.agent),
      skill: 'remember',
      summary: `queued ${item.kind}: ${collapseOneLine(args.text).slice(0, 120)}`,
      writes: [`${path} | (none) | ${item.entry}`],
    }),
  )
  await precheckRun(store, run, guardSource)
  await appendTransit(store, path, [item.entry], now.today, caller, guardSource, refuse)
  const runLogged = await appendRun(store, run, caller, guardSource, refuse)
  return { path, queued: true, since: item.since, runLogged }
}
