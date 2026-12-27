import { reshapeNoteFrontmatter } from '@kore/core/connectors/note-shape'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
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
import { sameFile } from './spelling'
import type { NoteStore, StoredNote } from './store'

/**
 * "Apply to N notes" (Mario, 2026-12-21: settings shape the notes written
 * from then on, and a button updates the old ones too: folder, name, type,
 * properties, never the text). `POST /<source>/apply` starts a job over
 * every note the source wrote (its table), which goes on in batches of
 * {@link APPLY_PER_RUN}: one right away, then one per call or cron run,
 * under the source's sync lease so a sync never writes a note being moved.
 * Each note gets its frontmatter rewritten from the look that wrote it
 * (`reshapeNoteFrontmatter`) and is moved where the current folder and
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
  /** Links a move could not rewrite: they still name the old path. */
  linksLeft: number
}

type ApplyResult = Omit<ApplyJob, 'to' | 'after' | 'total'> & { at: string }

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

function inFolder(path: string, folder: string): boolean {
  return folder === '' || path.startsWith(`${folder}/`)
}

/** Lexicographic: the first place two scores differ decides. */
function compareScores(left: readonly number[], right: readonly number[]): number {
  for (const [index, value] of left.entries()) {
    const diff = value - (right[index] ?? 0)
    if (diff !== 0) {
      return diff
    }
  }
  return 0
}

/**
 * The look that wrote the note: among those whose folder holds it, the one
 * carrying its type, then the one with more of its property keys in the
 * note, then the deepest folder; the newest on a tie (`to` comes first, so a
 * note already as `to` writes it is left alone). Reshaping from that look
 * alone never touches what another look's keys happen to share.
 */
function writerLook(
  looks: readonly ConnectorSettings[],
  path: string,
  data: Readonly<Record<string, unknown>>,
): ConnectorSettings | undefined {
  const tags = Array.isArray(data.tags) ? data.tags.map(String) : [String(data.tags ?? '')]
  const score = (look: ConnectorSettings): number[] => [
    tags.includes(look.type) ? 1 : 0,
    Object.values(look.properties).filter((key) => key !== false && key in data).length,
    look.folder.length,
  ]
  let best: { look: ConnectorSettings; score: number[] } | undefined
  for (const look of looks) {
    if (!inFolder(path, look.folder)) {
      continue
    }
    const next = score(look)
    if (best === undefined || compareScores(next, best.score) > 0) {
      best = { look, score: next }
    }
  }
  return best?.look
}

/**
 * The pattern's fields for the note as `look` wrote it: the properties under
 * its keys, and the title from the note's `# heading`, or from the file name
 * when `look` named files by the title alone.
 */
function fieldsOf(
  spec: CloudConnectorSpec,
  look: ConnectorSettings,
  note: StoredNote,
  data: Readonly<Record<string, unknown>>,
  stem: string,
): Record<string, string> {
  const values: Record<string, unknown> = {}
  for (const { key } of spec.shape.properties) {
    const written = look.properties[key]
    if (written !== false && written !== undefined) {
      values[key] = data[written]
    }
  }
  const heading = /^# (.+)$/m.exec(splitFrontmatter(note.source).body)?.[1]?.trim()
  const title = heading ?? (look.pattern.split('/').pop() === '{title}' ? stem : '')
  return { ...spec.fieldsOf(values), title }
}

/**
 * Where `to` puts the note `look` wrote: the same place under the new
 * folder, renamed by the new pattern when it changed and every field it
 * names can be told. The file name is spelled as the source spells its own.
 */
function targetOf(
  spec: CloudConnectorSpec,
  look: ConnectorSettings,
  to: ConnectorSettings,
  note: StoredNote,
  data: Readonly<Record<string, unknown>>,
): { dir: string; stem: string; renamed: boolean } {
  const inside = look.folder === '' ? note.path : note.path.slice(look.folder.length + 1)
  const parts = inside.replace(/\.md$/i, '').split('/')
  const stem = parts.pop() ?? ''
  const keep = {
    dir: [to.folder, ...parts].filter((part) => part !== '').join('/'),
    stem,
    renamed: false,
  }
  if (look.pattern === to.pattern) {
    return keep
  }
  const fields = fieldsOf(spec, look, note, data, stem)
  const named = [...to.pattern.matchAll(/\{(\w+)\}/g)].every(([, field = '']) => fields[field])
  if (!named) {
    return keep
  }
  const placed = renderNotePlacement(to.pattern, fields, stem)
  return {
    dir: [to.folder, placed.dir].filter((part) => part !== '').join('/'),
    stem: placed.stem,
    renamed: true,
  }
}

/**
 * The first free path for the target (the note's own, whatever its capitals, stays); null
 * when none is. A kept file name stays as it is; a new one, and any
 * same-name sibling, is spelled as the source spells its own.
 */
async function freePath(
  store: NoteStore,
  spec: CloudConnectorSpec,
  target: { dir: string; stem: string; renamed: boolean },
  current: string,
): Promise<string | null> {
  for (let ordinal = 1; ordinal <= MAX_ORDINAL; ordinal += 1) {
    const stem =
      ordinal === 1 && !target.renamed ? target.stem : spec.fileName(target.stem, ordinal)
    const name = `${stem}.md`
    const candidate = target.dir === '' ? name : `${target.dir}/${name}`
    if (sameFile(candidate, current)) {
      return current
    }
    if ((await store.get(candidate)) === null) {
      return candidate
    }
  }
  return null
}

interface Applied {
  /** Where the note is now. */
  path: string
  moved: boolean
  linksLeft: number
}

/** Bring one note in line with `to`; where it is now, or null when it couldn't be. */
async function applyToNote(
  store: NoteStore,
  spec: CloudConnectorSpec,
  looks: readonly ConnectorSettings[],
  to: ConnectorSettings,
  path: string,
): Promise<Applied | null> {
  // A move an earlier batch made but didn't record is followed, not lost.
  const note = (await store.get(path)) ?? (await store.followMoves(path))
  if (note === null) {
    return { path, moved: false, linksLeft: 0 }
  }
  const data = parseFrontmatter(splitFrontmatter(note.source).raw).data as Record<string, unknown>
  const look = writerLook([to, ...looks], note.path, data)
  if (look === undefined) {
    // Moved out of every folder by the user: it stays theirs.
    return { path: note.path, moved: false, linksLeft: 0 }
  }
  const reshape = (source: string): string | null =>
    reshapeNoteFrontmatter(source, spec.shape, look, to)
  const source = reshape(note.source)
  if (source === null) {
    // A new key is taken in this note: it keeps its place and keys, for a later try.
    return null
  }
  const target = await freePath(store, spec, targetOf(spec, look, to, note, data), note.path)
  if (target === null) {
    return null
  }
  if (target === note.path) {
    if (source !== note.source) {
      const outcome = await store.write({
        path: note.path,
        source,
        baseVersion: note.version,
        author: spec.author,
      })
      if (outcome.status !== 'ok') {
        return null
      }
    }
    return { path: note.path, moved: false, linksLeft: 0 }
  }
  const caller: Caller = {
    agent: spec.author,
    canWrite: true,
    why: `Applied the ${spec.connector.label} settings`,
  }
  try {
    // The rewrite and the move are one batch: a note is never left half applied.
    const moved = await moveNote(
      store,
      note.path,
      target,
      caller,
      (message) => {
        throw new Error(message)
      },
      {
        rewrite: (current) => {
          // Edited since it was read, so that a new key is now taken: nothing moves.
          const next = reshape(current)
          if (next === null) {
            throw new Error('a new key is taken')
          }
          return next
        },
      },
    )
    return { path: target, moved: true, linksLeft: moved.failed.length }
  } catch {
    return null
  }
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
    } else {
      job.moved += applied.moved ? 1 : 0
      job.linksLeft += applied.linksLeft
      if (applied.path !== row.path) {
        await db
          .prepare(`UPDATE ${spec.table} SET path = ?1 WHERE id = ?2`)
          .bind(applied.path, row.id)
          .run()
      }
    }
    job.after = row.id
    job.done += 1
  }
  if (results.length < APPLY_PER_RUN) {
    const { done, moved, failed, linksLeft } = job
    const result: ApplyResult = { at: new Date().toISOString(), done, moved, failed, linksLeft }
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
      linksLeft: 0,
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
