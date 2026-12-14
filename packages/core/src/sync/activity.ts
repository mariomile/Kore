import { z } from 'zod'
import { call } from '../ipc/invoke'
import { AGENT_TRAILER } from './agent-commits'

/**
 * The vault's activity log (Plan 33, A1): the backup repository's commits,
 * grouped into sittings (one author's run of work) with each author named:
 * an agent (its `Kore-Agent` trailer), the always-on host, or the owner.
 */

const activityFileSchema = z.object({
  path: z.string(),
  kind: z.enum(['added', 'modified', 'deleted', 'renamed']),
  oldPath: z.string().optional(),
})
export type ActivityFile = z.infer<typeof activityFileSchema>

/** The git identity the vault's repository commits the owner's own work as. */
export const gitIdentitySchema = z.object({ name: z.string(), email: z.string() })
export type GitIdentity = z.infer<typeof gitIdentitySchema>

const activityCommitSchema = z.object({
  commit: z.string(),
  timeMs: z.number(),
  authorName: z.string(),
  authorEmail: z.string(),
  summary: z.string(),
  trailers: z.array(z.object({ key: z.string(), value: z.string() })),
  files: z.array(activityFileSchema),
})
export type ActivityCommit = z.infer<typeof activityCommitSchema> & {
  /** Whether the owner made this commit ({@link byOwner}), judged when the log is read. */
  readonly byOwner: boolean
}

const activityPageSchema = z.object({
  commits: z.array(activityCommitSchema),
  next: z.string().nullable(),
  owner: gitIdentitySchema.nullable(),
})
export type ActivityPage = { readonly commits: ActivityCommit[]; readonly next: string | null }

/** One page of the commit log, newest first; `after` is a previous page's `next`. */
export async function gitActivity(
  after: string | null,
  limit: number,
  generation: number,
): Promise<ActivityPage> {
  const page = await call('git_activity', { after, limit, generation }, activityPageSchema)
  return {
    commits: page.commits.map((commit) => ({ ...commit, byOwner: byOwner(commit, page.owner) })),
    next: page.next,
  }
}

/** Who made a change. */
export type ActivityAuthor =
  | { readonly kind: 'agent'; readonly name: string }
  | { readonly kind: 'host'; readonly name: string }
  | { readonly kind: 'owner'; readonly name: string }

/** The name the `kore` CLI's always-on host commits under. */
const HOST_AUTHOR = 'Kore host'

/** The signature Kore's backup falls back to on a machine with no git identity. */
const BACKUP_ADDRESS = 'backup@kore.local'

/** The address GitHub gives a person editing on github.com (bots end in `[bot]`). */
const GITHUB_PERSON = /^(?!.*\[bot\]@)[^@]+@users\.noreply\.github\.com$/

/** Letters and digits only, lowercased: "Mario Miletta" and "mariomiletta" match. */
function squash(name: string): string {
  return name.toLowerCase().replaceAll(/[^\p{L}\p{N}]/gu, '')
}

/**
 * Addresses only agents commit from, trailer or not: Kore's own agent
 * address (`agent_identity.rs`), and the one Claude signs with when it
 * commits to the vault's git itself (a scheduled dream, a coding session).
 */
function isAgentAddress(email: string): boolean {
  return email.endsWith('@agents.kore') || email === 'noreply@anthropic.com'
}

/**
 * Whether the owner made a commit, given the identity their repository
 * commits as (`null` when git has none set: then every commit not from an
 * agent's own address is theirs). Theirs: that identity's address or name
 * (the same person on another machine), Kore's backup fallback, or the
 * owner editing on GitHub. Anything else is another writer, named by its
 * own author.
 */
export function byOwner(
  commit: Pick<ActivityCommit, 'authorName' | 'authorEmail'>,
  owner: GitIdentity | null,
): boolean {
  const email = commit.authorEmail.trim().toLowerCase()
  if (isAgentAddress(email)) {
    return false
  }
  if (owner === null || email === BACKUP_ADDRESS || GITHUB_PERSON.test(email)) {
    return true
  }
  const name = squash(commit.authorName)
  return email === owner.email.trim().toLowerCase() || (name !== '' && name === squash(owner.name))
}

/**
 * How a writer that signed only its git author reads: "knowledge-curator"
 * as "Knowledge curator", a name with capitals or spaces as written, no
 * name as its address's local part.
 */
function writerName(commit: Pick<ActivityCommit, 'authorName' | 'authorEmail'>): string {
  const name = commit.authorName.trim() || commit.authorEmail.trim().split('@')[0] || ''
  if (!/^[a-z0-9]+(?:[-_.][a-z0-9]+)*$/.test(name)) {
    return name
  }
  const words = name.replaceAll(/[-_.]+/g, ' ')
  return words.charAt(0).toUpperCase() + words.slice(1)
}

/**
 * Name a commit's author: the agent trailer wins, then the host, then a
 * writer that isn't the owner ({@link byOwner}) under its own name, else
 * the owner.
 */
export function activityAuthor(
  commit: Pick<ActivityCommit, 'authorName' | 'authorEmail' | 'trailers' | 'byOwner'>,
): ActivityAuthor {
  const agent = commit.trailers.find((trailer) => trailer.key === AGENT_TRAILER)?.value.trim()
  if (agent !== undefined && agent.length > 0) {
    return { kind: 'agent', name: agent }
  }
  if (commit.authorName === HOST_AUTHOR) {
    return { kind: 'host', name: HOST_AUTHOR }
  }
  if (!commit.byOwner) {
    const name = writerName(commit)
    if (name !== '') {
      return { kind: 'agent', name }
    }
  }
  return { kind: 'owner', name: commit.authorName }
}

/**
 * Stable key: one owner, one host, one key per agent name, spelled loosely
 * ("Knowledge curator" and "knowledge-curator" are one writer).
 */
export function activityAuthorKey(author: ActivityAuthor): string {
  return author.kind === 'agent'
    ? `agent:${author.name.toLowerCase().replaceAll(/[-_.\s]+/g, ' ')}`
    : author.kind
}

/** A note a sitting touched, with its net change across the sitting. */
export interface SittingNote {
  readonly path: string
  readonly kind: ActivityFile['kind']
  /** The newest commit in the sitting that touched the note. */
  readonly commit: string
}

/** One author's run of consecutive commits. */
export interface ActivitySitting {
  /** The newest commit's id: stable while older pages load. */
  readonly id: string
  readonly author: ActivityAuthor
  readonly startMs: number
  readonly endMs: number
  /** Commit ids, newest first. */
  readonly commits: readonly string[]
  readonly notes: readonly SittingNote[]
}

/** Commits further apart than this start a new sitting. */
export const SITTING_GAP_MS = 30 * 60 * 1000

/**
 * Group commits (newest first, as the log returns them) into sittings:
 * consecutive commits by the same author with no gap over `gapMs`. A note
 * keeps the kind of its oldest change in the sitting when that change
 * created it (an added-then-edited note reads as added), else its newest.
 */
export function groupSittings(
  commits: readonly ActivityCommit[],
  gapMs: number = SITTING_GAP_MS,
): ActivitySitting[] {
  return runsOf(commits.flatMap(withoutRuntimeFiles), gapMs).map(toSitting)
}

/**
 * The part of `.kore/` that git carries (agents' proposals, Plan 33 A2) is
 * Kore's own bookkeeping, not a note anyone changed: a commit keeps only its
 * other files, and one with nothing else leaves the log.
 */
const RUNTIME_DIR = '.kore/'

function withoutRuntimeFiles(commit: ActivityCommit): ActivityCommit[] {
  const files = commit.files.filter((file) => !file.path.startsWith(RUNTIME_DIR))
  if (files.length === commit.files.length) {
    return [commit]
  }
  return files.length === 0 ? [] : [{ ...commit, files }]
}

/** Split the log into runs: same author, each commit within `gapMs` of the next. */
function runsOf(commits: readonly ActivityCommit[], gapMs: number): ActivityCommit[][] {
  const runs: ActivityCommit[][] = []
  for (const commit of commits) {
    const run = runs.at(-1)
    const previous = run?.at(-1)
    const joins =
      previous !== undefined &&
      activityAuthorKey(activityAuthor(previous)) === activityAuthorKey(activityAuthor(commit)) &&
      previous.timeMs - commit.timeMs <= gapMs
    if (joins) {
      run!.push(commit)
    } else {
      runs.push([commit])
    }
  }
  return runs
}

/** One run as a sitting: commits newest first, each note once. */
function toSitting(run: readonly ActivityCommit[]): ActivitySitting {
  const newest = run[0]!
  const notes = new Map<string, SittingNote>()
  for (const commit of run) {
    for (const file of commit.files) {
      const seen = notes.get(file.path)
      if (seen === undefined) {
        notes.set(file.path, {
          path: file.path,
          kind: file.kind,
          commit: commit.commit,
        })
      } else if (file.kind === 'added' && seen.kind !== 'deleted') {
        notes.set(file.path, { ...seen, kind: 'added' })
      }
    }
  }
  return {
    id: newest.commit,
    author: activityAuthor(newest),
    startMs: run.at(-1)!.timeMs,
    endMs: newest.timeMs,
    commits: run.map((commit) => commit.commit),
    notes: [...notes.values()],
  }
}
