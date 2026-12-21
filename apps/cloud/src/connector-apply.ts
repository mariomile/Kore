import { reshapeNoteFrontmatter } from '@kore/core/connectors/note-shape'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import { collisionStem } from '@kore/core/graph/paths'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import type { Caller } from './caller'
import {
  connectorLooks,
  readConnectorSettings,
  type CloudConnectorSpec,
  type ConnectorSettings,
} from './connector-settings'
import { moveNote } from './move-note'
import { deleteSetting, dropLease, readSetting, saveSetting, takeLease } from './settings-row'
import type { NoteStore } from './store'

/**
 * "Apply to N notes" (Mario, 2026-12-21: settings shape the notes written
 * from then on, and a button updates the old ones too: folder, name, type,
 * properties, never the text). `POST /<source>/apply` starts a job over
 * every note the source wrote (its table), which goes on in batches of
 * {@link APPLY_PER_RUN}: one right away, then one per call or cron run,
 * under the source's sync lease so a sync never writes a note being moved.
 * Each note gets its frontmatter rewritten from whichever earlier look wrote
 * it (`reshapeNoteFrontmatter`) and is moved where the current folder and
 * pattern put it, links to it following; the body is never touched.
 */

/** Notes one batch updates: each is a read, a write and a move. */
const APPLY_PER_RUN = 60
/** Same-name files tried before a note keeps its place. */
const MAX_ORDINAL = 5

interface ApplyJob {
  /** The settings applied: the ones saved when the job started. */
  to: ConnectorSettings
  /** The last table id done; the next batch reads after it. */
  after: string
  done: number
  total: number
  moved: number
  failed: number
}

interface ApplyResult {
  at: string
  done: number
  moved: number
  failed: number
}

function jobKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:apply`
}

function resultKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:applied`
}

async function noteCount(db: D1Database, spec: CloudConnectorSpec): Promise<number> {
  const row = await db.prepare(`SELECT COUNT(*) AS n FROM ${spec.table}`).first<{ n: number }>()
  return row?.n ?? 0
}

/** What the apps draw the button from: how many notes, a job's progress, the last result. */
export async function applyStatus(
  db: D1Database,
  spec: CloudConnectorSpec,
): Promise<{
  notes: number
  applying: { done: number; total: number } | null
  lastApplied: ApplyResult | null
}> {
  const job = await readSetting<ApplyJob>(db, jobKey(spec))
  return {
    notes: await noteCount(db, spec),
    applying: job === null ? null : { done: job.done, total: job.total },
    lastApplied: await readSetting<ApplyResult>(db, resultKey(spec)),
  }
}

/** The property values `look` wrote into `source`, by field. */
function valuesIn(
  spec: CloudConnectorSpec,
  look: ConnectorSettings,
  source: string,
): Record<string, unknown> {
  const data = parseFrontmatter(splitFrontmatter(source).raw).data as Record<string, unknown>
  const values: Record<string, unknown> = {}
  for (const { key } of spec.shape.properties) {
    const written = look.properties[key]
    if (written !== false && written !== undefined) {
      values[key] = data[written]
    }
  }
  return values
}

function inFolder(path: string, folder: string): boolean {
  return folder === '' || path.startsWith(`${folder}/`)
}

/**
 * Where `to` puts the note at `path`, written by the newest look whose folder
 * holds it: the same place under the new folder, renamed by the new pattern
 * when it changed and the note's fields can be told. A note the user moved
 * out of every folder stays where they put it.
 */
function targetPath(
  spec: CloudConnectorSpec,
  looks: readonly ConnectorSettings[],
  to: ConnectorSettings,
  path: string,
  source: string,
): string {
  const look = looks.find((candidate) => inFolder(path, candidate.folder))
  if (look === undefined) {
    return path
  }
  const inside = look.folder === '' ? path : path.slice(look.folder.length + 1)
  const stem = (inside.split('/').pop() ?? inside).replace(/\.md$/i, '')
  const fields = spec.fieldsOf(valuesIn(spec, look, source), stem)
  const named = [...to.pattern.matchAll(/\{(\w+)\}/g)].every(([, field = '']) => fields[field])
  if (look.pattern === to.pattern || !named) {
    return [to.folder, inside].filter((part) => part !== '').join('/')
  }
  const { dir, stem: renamed } = renderNotePlacement(to.pattern, fields, stem)
  return [to.folder, dir, `${renamed}.md`].filter((part) => part !== '').join('/')
}

/** `path`, or its first free same-name sibling in the vault's spelling; null when none is free. */
async function freePath(store: NoteStore, path: string): Promise<string | null> {
  const stem = path.replace(/\.md$/i, '')
  for (let ordinal = 1; ordinal <= MAX_ORDINAL; ordinal += 1) {
    const candidate = `${collisionStem(stem, ordinal)}.md`
    if ((await store.get(candidate)) === null) {
      return candidate
    }
  }
  return null
}

/** Bring one note in line with `to`; its new path, or null when it couldn't be. */
async function applyToNote(
  store: NoteStore,
  spec: CloudConnectorSpec,
  looks: readonly ConnectorSettings[],
  to: ConnectorSettings,
  path: string,
): Promise<{ path: string; moved: boolean } | null> {
  const note = await store.get(path)
  if (note === null) {
    // Deleted since: nothing to apply, and nothing failed.
    return { path, moved: false }
  }
  const source = looks.reduce(
    (current, look) => reshapeNoteFrontmatter(current, spec.shape, look, to),
    note.source,
  )
  if (source !== note.source) {
    const outcome = await store.write({
      path,
      source,
      baseVersion: note.version,
      author: spec.author,
    })
    if (outcome.status !== 'ok') {
      return null
    }
  }
  const target = targetPath(spec, looks, to, path, note.source)
  if (target === path) {
    return { path, moved: false }
  }
  const free = await freePath(store, target)
  if (free === null) {
    return null
  }
  const caller: Caller = {
    agent: spec.author,
    canWrite: true,
    why: `Applied the ${spec.connector.label} settings`,
  }
  try {
    await moveNote(store, path, free, caller, (message) => {
      throw new Error(message)
    })
  } catch {
    return null
  }
  return { path: free, moved: true }
}

/** One batch of the job in progress, if any. Run it holding the source's lease. */
export async function runApply(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
): Promise<void> {
  const job = await readSetting<ApplyJob>(db, jobKey(spec))
  if (job === null) {
    return
  }
  const looks = await connectorLooks(db, spec)
  const { results } = await db
    .prepare(`SELECT id, path FROM ${spec.table} WHERE id > ?1 ORDER BY id LIMIT ?2`)
    .bind(job.after, APPLY_PER_RUN)
    .all<{ id: string; path: string }>()
  for (const row of results) {
    const applied = await applyToNote(store, spec, looks, job.to, row.path)
    if (applied === null) {
      job.failed += 1
    } else if (applied.moved) {
      job.moved += 1
      await db
        .prepare(`UPDATE ${spec.table} SET path = ?1 WHERE id = ?2`)
        .bind(applied.path, row.id)
        .run()
    }
    job.after = row.id
    job.done += 1
  }
  if (results.length < APPLY_PER_RUN) {
    const result: ApplyResult = {
      at: new Date().toISOString(),
      done: job.done,
      moved: job.moved,
      failed: job.failed,
    }
    await saveSetting(db, resultKey(spec), result)
    await deleteSetting(db, jobKey(spec))
  } else {
    await saveSetting(db, jobKey(spec), job)
  }
}

/**
 * `POST /<source>/apply`: start the job over the current settings (a job
 * already going keeps its own), run a batch now unless a sync holds the
 * lease, and answer the source's status. The apps call it again while
 * `applying` stays set; the cron finishes it otherwise.
 */
export async function handleApplyPost(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
  status: () => Promise<Record<string, unknown>>,
): Promise<Response> {
  if ((await readSetting<ApplyJob>(db, jobKey(spec))) === null) {
    const job: ApplyJob = {
      to: await readConnectorSettings(db, spec),
      after: '',
      done: 0,
      total: await noteCount(db, spec),
      moved: 0,
      failed: 0,
    }
    await saveSetting(db, jobKey(spec), job)
  }
  const lease = await takeLease(db, spec.lease, new Date())
  if (lease !== null) {
    try {
      await runApply(db, store, spec)
    } finally {
      await dropLease(db, spec.lease, lease)
    }
  }
  return Response.json(await status())
}
