import { z } from 'zod'
import { call } from '../ipc/invoke'

/**
 * Typed bindings for the Rust git primitives (Plan 12). The Rust layer is
 * remote-agnostic — URLs and per-call tokens, nothing GitHub-specific (that
 * lives in `./github`). Policy (cadence, retries, product states) is
 * `./engine`'s job; these are the verbs it composes.
 */

/** Snapshot of the graph's backup repository (cheap — no working-tree scan). */
export const gitStatusSchema = z.object({
  initialized: z.boolean(),
  branch: z.string().nullable(),
  remoteUrl: z.string().nullable(),
  ahead: z.number(),
  behind: z.number(),
  inProgress: z.boolean(),
})
export type GitStatus = z.infer<typeof gitStatusSchema>

/** A file excluded from backup by the size guardrail (GitHub hard-fails >100 MB). */
export const skippedFileSchema = z.object({
  path: z.string(),
  size: z.number(),
})
export type SkippedFile = z.infer<typeof skippedFileSchema>

export const commitOutcomeSchema = z.object({
  /** False when the tree already matched HEAD — nothing new to back up. */
  committed: z.boolean(),
  /** The new commit, or `null` when `committed` is false. */
  sha: z.string().nullable(),
  /** Unpushed local commits (vs the last fetch) — the engine's skip-push gate. */
  ahead: z.number(),
  skippedLargeFiles: z.array(skippedFileSchema),
})
export type CommitOutcome = z.infer<typeof commitOutcomeSchema>

/**
 * Where the current branch stands relative to the just-fetched remote branch:
 * `ahead` = local commits the remote lacks (a push is due), `behind` = remote
 * commits not yet merged locally (a merge is due).
 */
export const remoteDeltaSchema = z.object({
  ahead: z.number(),
  behind: z.number(),
})
export type RemoteDelta = z.infer<typeof remoteDeltaSchema>

/** A file a merge rewrote on disk — same shape as the watcher's FileChange. */
export const changedFileSchema = z.object({
  path: z.string(),
  kind: z.enum(['upsert', 'remove']),
  /** Last-modified time (epoch ms; upserts only) — real mtime for the reindex. */
  modifiedMs: z.number().optional(),
})
export type ChangedFile = z.infer<typeof changedFileSchema>

/** The commits behind a conflicted merge: local, fetched, their merge base, and when each side committed. */
export const mergeSidesSchema = z.object({
  ours: z.string(),
  theirs: z.string(),
  base: z.string().nullable(),
  /** Commit times (epoch seconds): which side's edit is newer. */
  oursTime: z.number(),
  theirsTime: z.number(),
})
export type MergeSides = z.infer<typeof mergeSidesSchema>

export const mergeOutcomeSchema = z.object({
  kind: z.enum(['upToDate', 'fastForward', 'merged', 'mergedWithConflicts']),
  conflictedPaths: z.array(z.string()),
  /**
   * Every file the merge changed. The caller reindexes these directly —
   * pulls must not depend on the file watcher being up (on launch it may
   * not be yet) to keep the index in step with the notes.
   */
  changedFiles: z.array(changedFileSchema),
  /**
   * The commits behind a conflicted merge (local, fetched, merge base), so
   * conflicted notes can be re-merged Markdown-aware. Absent otherwise.
   */
  sides: mergeSidesSchema.nullable().optional(),
})
export type MergeOutcome = z.infer<typeof mergeOutcomeSchema>

export const pushOutcomeSchema = z.object({
  pushed: z.boolean(),
  nonFastForward: z.boolean(),
  rejectionMessage: z.string().nullable(),
})
export type PushOutcome = z.infer<typeof pushOutcomeSchema>

/** Snapshot the backup repository (cheap, no network). */
export async function gitStatus(generation: number): Promise<GitStatus> {
  return await call('git_status', { generation }, gitStatusSchema)
}

/**
 * Initialize (or adopt) the graph repository; `remoteUrl` points `origin` at
 * the backup remote and `branch` aligns the local branch with the remote's
 * default (an existing repo on `master` must not end up shadowed by a
 * parallel local `main`). Idempotent.
 */
export async function gitSetup(
  remoteUrl: string | null,
  branch: string | null,
  generation: number,
): Promise<GitStatus> {
  return await call('git_setup', { remoteUrl, branch, generation }, gitStatusSchema)
}

/**
 * Stop backing this graph up: drop the `origin` remote. The repository and
 * its history stay; the machine-level GitHub credential is untouched.
 */
export async function gitDisconnect(generation: number): Promise<GitStatus> {
  return await call('git_disconnect', { generation }, gitStatusSchema)
}

/**
 * Clone a backup repository into an absolute `path` (restore on a fresh
 * machine — runs before any graph is open). Refuses non-empty destinations.
 * `depth` makes it a shallow clone of only the newest commits.
 */
export async function gitClone(
  url: string,
  path: string,
  token: string | null,
  options: { depth?: number } = {},
): Promise<void> {
  await call('git_clone', { url, path, token, depth: options.depth ?? null }, z.null())
}

/**
 * Commit every pending change (no-op when the tree is clean). `fallbackMessage`
 * is used only when Rust cannot derive a clearer subject from staged paths.
 */
export async function gitCommitAll(
  fallbackMessage: string,
  generation: number,
): Promise<CommitOutcome> {
  return await call('git_commit_all', { message: fallbackMessage, generation }, commitOutcomeSchema)
}

/** One note an agent wrote through `kore mcp`, from its journal. */
export const agentWriteSchema = z.object({
  /** Epoch milliseconds. */
  at: z.number(),
  /** The agent's name and commit address, as `kore mcp` resolved them. */
  agent: z.string(),
  email: z.string(),
  /** Graph-relative path. */
  path: z.string(),
  /** The reason the agent gave for the write, when it gave one. */
  why: z.string().optional(),
})
export type AgentWrite = z.infer<typeof agentWriteSchema>

export const agentWritesSchema = z.object({
  writes: z.array(agentWriteSchema),
  /** Journal lines read (malformed ones included) — what to clear afterwards. */
  lines: z.number(),
})
export type AgentWrites = z.infer<typeof agentWritesSchema>

/** The agent-write journal `kore mcp` keeps under `.kore/`. */
export async function gitAgentWrites(generation: number): Promise<AgentWrites> {
  return await call('git_agent_writes', { generation }, agentWritesSchema)
}

/** A write an agent made through Kore Cloud: the name Kore Cloud stored for it. */
export interface CloudAgentWrite {
  readonly agent: string
  readonly path: string
  readonly why: string | null
}

/**
 * Journal writes agents made through Kore Cloud, so the next backup commits
 * them under each agent like a `kore mcp` write (the app resolves the name
 * and address the same way the CLI does).
 */
export async function gitAgentWritesRecord(
  writes: readonly CloudAgentWrite[],
  generation: number,
): Promise<void> {
  await call('git_agent_writes_record', { writes, generation }, z.null())
}

/** Drop the first `lines` journal lines, keeping anything appended since. */
export async function gitAgentWritesClear(lines: number, generation: number): Promise<void> {
  await call('git_agent_writes_clear', { lines, generation }, z.null())
}

/** The author of a {@link gitCommitPaths} commit and the trailer naming it. */
export interface CommitAuthor {
  readonly name: string
  readonly email: string
  /** `Key: value` line appended to the commit message. */
  readonly trailer: string
}

/**
 * Commit only `paths` (graph-relative), authored by `author` and committed by
 * the repository's own identity; the rest of the working tree stays pending.
 */
export async function gitCommitPaths(
  paths: readonly string[],
  author: CommitAuthor,
  fallbackMessage: string,
  generation: number,
): Promise<CommitOutcome> {
  return await call(
    'git_commit_paths',
    {
      paths,
      authorName: author.name,
      authorEmail: author.email,
      trailer: author.trailer,
      message: fallbackMessage,
      generation,
    },
    commitOutcomeSchema,
  )
}

/** Fetch `origin`; returns ahead/behind for the current branch. */
export async function gitFetch(token: string | null, generation: number): Promise<RemoteDelta> {
  return await call('git_fetch', { token, generation }, remoteDeltaSchema)
}

/**
 * Merge the fetched remote branch. Conflicts are committed into the notes as
 * labeled markers — the repo is never left mid-merge, and the indexer turns
 * the markers into `Needs review` flags.
 */
export async function gitMergeRemote(generation: number): Promise<MergeOutcome> {
  return await call('git_merge_remote', { generation }, mergeOutcomeSchema)
}

/**
 * Files each side removed since the local branch and the fetched remote
 * branch diverged: `incoming` = what merging would delete here, `outgoing` =
 * what pushing would delete on the remote, `tracked` = files in their common
 * ancestor. Unchanged moves count as renames, not deletions.
 */
export const syncDeletionsSchema = z.object({
  incoming: z.number(),
  outgoing: z.number(),
  tracked: z.number(),
})
export type SyncDeletions = z.infer<typeof syncDeletionsSchema>

/** Count what the next merge or push would delete; writes nothing. */
export async function gitSyncDeletions(generation: number): Promise<SyncDeletions> {
  return await call('git_sync_deletions', { generation }, syncDeletionsSchema)
}

/** Push to `origin`; rejections come back as data, not thrown errors. */
export async function gitPush(token: string | null, generation: number): Promise<PushOutcome> {
  return await call('git_push', { token, generation }, pushOutcomeSchema)
}

/** One entry in a note's version timeline (newest first). */
export const noteVersionSchema = z.object({
  /** Full commit id — the handle {@link gitNoteVersion} takes. */
  commit: z.string(),
  /** Commit time, epoch milliseconds. */
  timeMs: z.number(),
  /** First line of the commit message (the sync loop's generated subject). */
  summary: z.string(),
})
export type NoteVersion = z.infer<typeof noteVersionSchema>

/**
 * A note's version timeline: the local backup repository's commits (newest
 * first) where the note's content changed. Cheap tree walks — no network —
 * and an empty list when the graph has no history yet.
 */
/**
 * Snapshot before an agent run: commit pending changes and return `HEAD`'s
 * id (`null` on an unborn repository) — the baseline {@link gitChangedSince}
 * diffs against, and itself a restorable version in every note's history.
 */
export async function gitAgentSnapshot(generation: number): Promise<string | null> {
  return await call('git_agent_snapshot', { generation }, z.string().nullable())
}

/** Graph-relative paths that differ from a snapshot commit — what a run touched. */
export async function gitChangedSince(commit: string, generation: number): Promise<string[]> {
  return await call('git_changed_since', { commit, generation }, z.array(z.string()))
}

export async function gitNoteHistory(
  path: string,
  generation: number,
  limit?: number,
): Promise<NoteVersion[]> {
  return await call('git_note_history', { path, limit, generation }, z.array(noteVersionSchema))
}

/** The note's content at one commit of its timeline. */
export async function gitNoteVersion(
  commit: string,
  path: string,
  generation: number,
): Promise<string> {
  return await call('git_note_version', { commit, path, generation }, z.string())
}
