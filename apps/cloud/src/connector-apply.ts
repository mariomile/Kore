import { reshapeNoteFrontmatter } from '@kore/core/connectors/note-shape'
import { errorMessage } from '@kore/core/errors'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import {
  BYTE_ORDER_MARK,
  candidatePaths,
  freePaths,
  isOutage,
  noteOfRow,
  notesAfter,
  originOf,
  pathsFor,
  placedBySync,
  rememberNote,
  type NoteRow,
} from './connector-notes'
import {
  forgetOlderLooks,
  inFolder,
  olderLooks,
  readConnectorSettings,
  type CloudConnectorSpec,
  type ConnectorSettings,
} from './connector-settings'
import { fieldsInName, olderLook, olderName } from './connector-older-notes'
import { isAllowanceSpent } from './d1-errors'
import { moveNote } from './move-note'
import { deleteSetting, readSetting, saveSetting } from './settings-row'
import { sameFile } from './spelling'
import type { NoteStore } from './store'

/**
 * "Apply to N notes" (settings shape the notes written from then on, and a
 * button updates the old ones too: folder, name, type, properties, never the
 * text). `POST /<source>/apply` starts a job over every note the source wrote
 * (its table), which goes on in batches of {@link APPLY_PER_RUN}: one right
 * away, then one per call or cron run, under the source's sync lease so a sync
 * never writes a note being moved. Each note goes from the settings its row
 * says wrote it to the job's, links to it following; the body is never
 * touched. A note renamed since is found by its id, or counts as failed when it
 * has none; one moved by the user out of the folder is left alone.
 */

/** Notes one batch updates: each is a read, a write and a move. */
const APPLY_PER_RUN = 60

interface ApplyJob {
  /** The settings applied: the ones saved when the job started. */
  to: ConnectorSettings
  /** The last table id done; the next batch reads after it. */
  after: string
  done: number
  total: number
  moved: number
  failed: number
  /** Links a move could not rewrite: they still name the old path. */
  linksLeft: number
  /** Table ids of the notes at which a database error stopped a run. */
  stoppedAt?: string[]
}

type ApplyResult = Omit<ApplyJob, 'to' | 'after' | 'total' | 'stoppedAt'> & { at: string }

/** What a batch works with. */
interface ApplyRun {
  readonly db: D1Database
  readonly store: NoteStore
  readonly spec: CloudConnectorSpec
  readonly to: ConnectorSettings
  /** The settings an older note may have been written with. */
  readonly olderLooks: readonly ConnectorSettings[]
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

/** The pattern's fields for a note `look` wrote, all but the title: its properties under that look's keys. */
function fieldsOf(
  spec: CloudConnectorSpec,
  look: ConnectorSettings,
  data: Readonly<Record<string, unknown>>,
): Record<string, string> {
  const values: Record<string, unknown> = {}
  for (const { key } of spec.shape.properties) {
    const written = look.properties[key]
    if (written !== false && written !== undefined) {
      values[key] = data[written]
    }
  }
  return spec.fieldsOf(values)
}

/**
 * The first free path where `to` puts a note now in `folder` (its own,
 * whatever its capitals, stays): the same place under the new folder,
 * renamed by the new pattern when `renamed` has the fields for it.
 */
async function targetPath(
  store: NoteStore,
  spec: CloudConnectorSpec,
  to: ConnectorSettings,
  note: { id: string; path: string; folder: string; renamed: Record<string, string> | null },
): Promise<string> {
  const { id, path, folder, renamed } = note
  const inside = (folder === '' ? path : path.slice(folder.length + 1)).split('/')
  const stem = (inside.pop() ?? '').replace(/\.md$/i, '')
  const dir = [to.folder, ...inside].filter((part) => part !== '').join('/')
  const paths =
    renamed === null
      ? candidatePaths(spec, { dir, stem, first: stem }, id)
      : pathsFor(spec, to, id, renamed)
  if (sameFile(paths[0] ?? '', path)) {
    return path
  }
  const free = new Set(await freePaths(store, paths))
  const target = paths.find((candidate) => sameFile(candidate, path) || free.has(candidate))
  if (target === undefined) {
    throw new Error('no free name for it in its new folder')
  }
  return sameFile(target, path) ? path : target
}

interface Applied {
  readonly moved: boolean
  readonly linksLeft: number
}

const LEFT_ALONE: Applied = { moved: false, linksLeft: 0 }

/** How the note at hand was written, as far as it is known. */
interface Written {
  /** The settings that wrote its type, tags and properties. */
  readonly look: ConnectorSettings
  /** The folder of the sync's that holds it. */
  readonly folder: string
  /** The pattern's fields as the note has them. */
  readonly fields: Record<string, string>
  readonly title: string | undefined
  /** The pattern that named its file; `null` when its name is the user's. */
  readonly pattern: string | null
}

/** Whether the sync gave a note its place: it is where the sync left it, or moved by nobody else since. */
async function isPlaced(
  db: D1Database,
  spec: CloudConnectorSpec,
  { path, origin }: NoteRow,
): Promise<boolean> {
  return (
    origin?.path !== undefined &&
    (sameFile(origin.path, path) || (await placedBySync(db, spec, path)))
  )
}

/** How `row`'s note, now at `row.path`, was written; `null` when it isn't the sync's to touch. */
async function writtenAs(
  { db, spec, to, olderLooks: looks }: ApplyRun,
  row: NoteRow,
  source: string,
): Promise<Written | null> {
  // With a byte-order mark, the rewrite says what is wrong.
  const { raw, body } = splitFrontmatter(source.replace(BYTE_ORDER_MARK, ''))
  const { data } = parseFrontmatter(raw)
  const { origin, path } = row
  const look = origin === null ? olderLook([to, ...looks], path, data) : origin.look
  if (look === null) {
    return null
  }
  // In the new folder already: moved by a run that stopped before it could say so.
  const [folder] = [look.folder, to.folder]
    .filter((one) => inFolder(path, one))
    .sort((first, second) => second.length - first.length)
  if (folder === undefined) {
    return null
  }
  const heading = /^\s*# (.+)/.exec(body)?.[1]?.trim()
  const fields = fieldsOf(spec, look, data)
  if (origin === null) {
    const looked = await olderName(db, spec, [to, ...looks], row, { fields, heading })
    const { pattern, title } = looked
    return {
      look,
      folder,
      fields: { ...fields, ...looked.read, title: title ?? '' },
      title,
      pattern,
    }
  }
  const pattern = (await isPlaced(db, spec, row)) ? look.pattern : null
  const title = origin.title ?? heading
  const named = { ...fields, title: title ?? '' }
  const read = pattern === null ? {} : fieldsInName(spec, { folder, pattern }, row, named)
  return { look, folder, fields: { ...named, ...read }, title, pattern }
}

/** Bring one item's note in line with the job's settings; throws when it can't be, having changed nothing. */
async function applyToNote(run: ApplyRun, row: NoteRow): Promise<Applied> {
  const { db, store, spec, to } = run
  const note = await noteOfRow(db, store, spec, row)
  const written =
    note === null ? null : await writtenAs(run, { ...row, path: note.path }, note.source)
  if (note === null || written === null) {
    return LEFT_ALONE
  }
  const { look, folder, fields, title, pattern } = written
  const reshape = (source: string): string => {
    const next = reshapeNoteFrontmatter(source, spec.shape, look, to)
    if (next === null) {
      throw new Error('it uses the name of a new property for something else')
    }
    return next
  }
  const source = reshape(note.source)
  const told = [...to.pattern.matchAll(/\{(\w+)\}/g)].every(([, field = '']) => fields[field])
  const renamed = pattern !== null && pattern !== to.pattern && told ? fields : null
  const target = await targetPath(store, spec, to, { ...row, path: note.path, folder, renamed })
  let linksLeft = 0
  if (target !== note.path) {
    const caller = {
      agent: spec.author,
      canWrite: true,
      why: `Applied the ${spec.connector.label} settings`,
    }
    // The rewrite and the move are one batch: a note is never left half applied.
    const moved = await moveNote(store, note.path, target, caller, { rewrite: reshape })
    linksLeft = moved.failed.length
  } else if (source !== note.source) {
    const outcome = await store.write({
      path: note.path,
      source,
      baseVersion: note.version,
      author: spec.author,
    })
    if (outcome.status !== 'ok') {
      throw new Error('it changed meanwhile')
    }
  }
  await rememberNote(db, spec, {
    id: row.id,
    path: target,
    origin: originOf(spec, source, {
      // A file that could not take the new name still has the old pattern's.
      look: renamed === null && pattern !== null ? { ...to, pattern } : to,
      title,
      path: pattern === null ? undefined : target,
    }),
  })
  return { moved: target !== note.path, linksLeft }
}

/**
 * One batch of the job in progress, if any. Run it holding the source's
 * lease. A note that can't be brought in line counts as failed and stays as
 * it was; answers what is wrong with the last such one, or null.
 *
 * A database error stops the run, since it is seldom about the note at hand.
 * A note it stopped at before is stepped over, and counts as failed once
 * another one goes through or it is the only one left: while none does, the
 * database is what fails, and the job waits.
 */
export async function runApply(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
): Promise<string | null> {
  const job = await readSetting<ApplyJob>(db, jobKey(spec))
  if (job === null) {
    return null
  }
  const { to, stoppedAt = [] } = job
  const run: ApplyRun = { db, store, spec, to, olderLooks: await olderLooks(db, spec) }
  const rows = await notesAfter(db, spec, job.after, APPLY_PER_RUN)
  let problem: string | null = null
  let stepped: { readonly row: NoteRow; readonly cause: unknown }[] = []
  const fail = ({ row, cause }: (typeof stepped)[number]): void => {
    job.failed += 1
    job.done += 1
    problem = `The settings could not be applied to ${row.path}: ${errorMessage(cause)}`
  }
  // Kept at each note, so that a run cut short is gone on with, not repeated.
  const goOnAfter = async (row: NoteRow): Promise<void> => {
    for (const over of stepped) {
      fail(over)
    }
    stepped = []
    job.after = row.id
    await saveSetting(db, jobKey(spec), job)
  }
  for (const row of rows) {
    try {
      const { moved, linksLeft } = await applyToNote(run, row)
      job.moved += moved ? 1 : 0
      job.linksLeft += linksLeft
      job.done += 1
    } catch (cause) {
      if (!isOutage(cause)) {
        fail({ row, cause })
      } else if (stoppedAt.includes(row.id) && !isAllowanceSpent(cause)) {
        stepped.push({ row, cause })
        continue
      } else {
        await saveSetting(db, jobKey(spec), { ...job, stoppedAt: [...stoppedAt, row.id] })
        throw cause
      }
    }
    await goOnAfter(row)
  }
  const last = stepped.at(-1)
  if (last !== undefined) {
    if (stepped.length > 1 && job.done === job.failed) {
      throw last.cause
    }
    await goOnAfter(last.row)
  }
  if (rows.length < APPLY_PER_RUN) {
    const { done, moved, failed, linksLeft } = job
    const result: ApplyResult = { at: new Date().toISOString(), done, moved, failed, linksLeft }
    await saveSetting(db, resultKey(spec), result)
    await deleteSetting(db, jobKey(spec))
    await forgetOlderLooks(db, spec)
  }
  return problem
}

/** Start the job over the current settings; one already going keeps its own. */
export async function startApply(db: D1Database, spec: CloudConnectorSpec): Promise<void> {
  if ((await readSetting<ApplyJob>(db, jobKey(spec))) !== null) {
    return
  }
  const job: ApplyJob = {
    to: await readConnectorSettings(db, spec),
    after: '',
    done: 0,
    total: await noteCount(db, spec),
    moved: 0,
    failed: 0,
    linksLeft: 0,
  }
  await saveSetting(db, jobKey(spec), job)
}
