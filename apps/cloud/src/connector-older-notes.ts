import { pathsFor, placedBySync, type NoteRow } from './connector-notes'
import { inFolder, type CloudConnectorSpec, type ConnectorSettings } from './connector-settings'
import { sameFile } from './spelling'

/**
 * How a note was written that a Worker before 0.28.0 recorded without saying
 * so (no `origin`, see `./connector-notes`): read from the note itself, among
 * the settings of that time (`olderLooks` in `./connector-settings`). The
 * first "Apply" that brings it in line records its origin, and from then on
 * nothing is guessed.
 */

/** Lexicographic: the first place two scores differ decides. */
function compareScores(left: readonly number[], right: readonly number[]): number {
  const place = left.findIndex((value, index) => value !== right[index])
  return place === -1 ? 0 : (left[place] ?? 0) - (right[place] ?? 0)
}

/**
 * The settings that wrote the type, tags and properties of the note at
 * `path`: among those whose folder holds it, the ones with its type, then
 * with most of its property keys, then of its tags, then the deepest folder;
 * the first on a tie. Settings that tie differ in nothing the note shows, but
 * maybe in the file name ({@link olderName}).
 */
export function olderLook(
  looks: readonly ConnectorSettings[],
  path: string,
  data: Readonly<Record<string, unknown>>,
): ConnectorSettings | null {
  const tags = new Set([data.tags ?? []].flat().map(String))
  const [best] = looks
    .filter(({ folder }) => inFolder(path, folder))
    .map((look) => ({
      look,
      score: [
        tags.has(look.type) ? 1 : 0,
        Object.values(look.properties).filter((key) => key !== false && key in data).length,
        look.tags.filter((tag) => tags.has(tag)).length,
        look.folder.length,
      ],
    }))
    .sort((first, second) => compareScores(second.score, first.score))
  return best?.look ?? null
}

/** What an older note's file name tells. */
interface OlderName {
  /** The pattern that named the file; `null`: none did, the name is the user's. */
  readonly pattern: string | null
  readonly title: string | undefined
  /** Fields the note itself doesn't say, read in its name. */
  readonly read: Readonly<Record<string, string>>
}

type Place = Pick<ConnectorSettings, 'folder' | 'pattern'>
type Fields = Readonly<Record<string, string>>

/** Stand for the values in a rendered name: letters that no spelling of a file name changes. */
const MARK_RE = /kvq([a-z]+)kvq/g

/**
 * What the path of a note holds where `place` puts the fields `missing`
 * (one that the pattern leaves out is not in the answer); `null` when no
 * value of theirs gives it that path. A number at the end is the title's,
 * else the one a taken name got: what is read is as short as it can be, but
 * for the title.
 */
function readInPath(
  spec: CloudConnectorSpec,
  place: Place,
  { id, path }: Pick<NoteRow, 'id' | 'path'>,
  fields: Fields,
  missing: readonly string[],
): Fields | null {
  const marks = Object.fromEntries(missing.map((name) => [name, `kvq${name}kvq`]))
  const readings = pathsFor(spec, place, id, { ...fields, ...marks }).flatMap((marked) => {
    const seen = new Set<string>()
    const shape = marked
      .normalize('NFC')
      .replaceAll(/[\\^$.*+?()[\]{}|]/g, String.raw`\$&`)
      .replaceAll(MARK_RE, (_, name: string) => {
        const group = seen.has(name)
          ? String.raw`\k<${name}>`
          : `(?<${name}>[^/]+${name === 'title' ? '' : '?'})`
        seen.add(name)
        return group
      })
    const found = new RegExp(`^${shape}$`, 'iu').exec(path.normalize('NFC'))
    return found === null ? [] : [{ ...found.groups }]
  })
  const rest = ({ title: _, ...others }: Fields): number => Object.values(others).join('').length
  const [best] = readings
    .filter((read) =>
      pathsFor(spec, place, id, { ...fields, ...read }).some((own) => sameFile(own, path)),
    )
    .sort((first, second) => rest(first) - rest(second))
  return best ?? null
}

function emptyOnes(fields: Fields): string[] {
  return Object.keys(fields).filter((name) => fields[name] === '')
}

/** The fields a note doesn't say, whose property was off, as they are in the name that `place` gave it. */
export function fieldsInName(
  spec: CloudConnectorSpec,
  place: Place,
  row: Pick<NoteRow, 'id' | 'path'>,
  fields: Fields,
): Fields {
  const read = (missing: readonly string[]) => readInPath(spec, place, row, fields, missing)
  return read([]) ?? read(emptyOnes(fields)) ?? {}
}

/**
 * Which pattern among `looks` named the note at `path`, if the sync did
 * ({@link placedBySync}): an Apply may have moved it to the folder of later
 * settings under its old name, so any pattern in any folder. What the note
 * says is in the name exactly; only when no pattern fits so, a field it
 * doesn't say (its property was off) may be anything. A title the text
 * doesn't tell (`heading`) is the shortest one found, since "Author - Title"
 * fits `{title}` too.
 */
export async function olderName(
  db: D1Database,
  spec: CloudConnectorSpec,
  looks: readonly ConnectorSettings[],
  row: Pick<NoteRow, 'id' | 'path'>,
  { fields, heading }: { fields: Fields; heading: string | undefined },
): Promise<OlderName> {
  const users: OlderName = { pattern: null, title: heading, read: {} }
  if (!(await placedBySync(db, spec, row.path))) {
    return users
  }
  const folders = new Set(
    looks.map(({ folder }) => folder).filter((one) => inFolder(row.path, one)),
  )
  const patterns = new Set(looks.map(({ pattern }) => pattern))
  const named = { ...fields, title: heading ?? '' }
  const bestReading = (missing: readonly string[]) =>
    [...patterns]
      .flatMap((pattern) =>
        [...folders].flatMap((folder) => {
          const read = readInPath(spec, { folder, pattern }, row, named, missing)
          return read === null ? [] : [{ pattern, read }]
        }),
      )
      .sort(
        (first, second) => (first.read.title ?? '').length - (second.read.title ?? '').length,
      )[0]
  const best = bestReading(heading === undefined ? ['title'] : []) ?? bestReading(emptyOnes(named))
  return best === undefined ? users : { ...best, title: heading ?? best.read.title }
}
