/** A note around the one being read. */
export interface FollowNote {
  readonly path: string
  /** The note's type (`type/meeting` is `meeting`), or null for a plain note. */
  readonly type: string | null
  /** When it last changed; only the order matters. */
  readonly updated: number
  readonly daily: boolean
  /** Another note took its place. */
  readonly replaced: boolean
}

/** A link between two notes, as written: `from` links to `to`. */
export interface FollowEdge {
  readonly from: string
  readonly to: string
  /** The property the link is the value of, or null for a link in the text. */
  readonly relation: string | null
}

/** A note worth reading next, and why. */
export interface NoteToFollow {
  readonly path: string
  readonly why: string
}

/** How many notes to follow come with a note an agent reads. */
export const FOLLOW_LIMIT = 5

/** Notes under one relation, so one long list never fills the answer. */
const PER_RELATION = 2

const REPLACES = new Set(['supersedes', 'replaces'])
const REPLACED_BY = new Set(['superseded_by', 'replaced_by'])

/** The key relations compare by: capitals, spaces and dashes don't tell two apart. */
export function relationKey(relation: string): string {
  return relation
    .toLowerCase()
    .split(/[\s-]+/)
    .filter((word) => word !== '')
    .join('_')
}

/** Whether a relation says that its note took the place of the one it names. */
export function isReplacesRelation(relation: string): boolean {
  return REPLACES.has(relationKey(relation))
}

/** Whether a relation names the note that took this one's place. */
export function isReplacedByRelation(relation: string): boolean {
  return REPLACED_BY.has(relationKey(relation))
}

/** `items` in groups by key, in the order the keys first appear. */
function grouped<Item>(items: readonly Item[], keyOf: (item: Item) => string): Item[][] {
  const groups = new Map<string, Item[]>()
  for (const item of items) {
    const key = keyOf(item)
    const group = groups.get(key)
    if (group === undefined) {
      groups.set(key, [item])
    } else {
      group.push(item)
    }
  }
  return [...groups.values()]
}

/**
 * The notes to follow from `center`, best first: the one that replaced it, the
 * notes its own relations name, the latest of each type that names it, then
 * the links in the text. `notes` holds the notes that may be offered: a caller
 * leaves out private notes, and an edge to a note that is not there counts for
 * nothing. Mirrored by the CLI and by the Native apps;
 * `fixtures/follow-parity.json` keeps them the same.
 */
export function notesToFollow(
  center: string,
  notes: readonly FollowNote[],
  edges: readonly FollowEdge[],
): NoteToFollow[] {
  const byPath = new Map(notes.map((note) => [note.path, note]))
  const ends = edges
    .filter(({ relation }) => relation === null || relationKey(relation) !== 'up')
    .flatMap(({ from, to, relation }) => {
      const isOut = from === center
      const note = byPath.get(isOut ? to : from)
      return (isOut || to === center) && note !== undefined && note.path !== center
        ? [{ note, relation, isOut }]
        : []
    })
    .sort(
      (left, right) =>
        right.note.updated - left.note.updated || (left.note.path < right.note.path ? -1 : 1),
    )

  const follow = new Map<string, string>()
  const add = (note: FollowNote, why: string): void => {
    if (!follow.has(note.path)) {
      follow.set(note.path, why)
    }
  }

  const named = ends.flatMap(({ note, relation, isOut }) =>
    relation === null ? [] : [{ note, relation, isOut }],
  )
  for (const { note, relation, isOut } of named) {
    if (!note.daily && (isOut ? isReplacedByRelation(relation) : isReplacesRelation(relation))) {
      add(note, 'newer version of this note')
    }
  }

  const isOffered = (note: FollowNote): boolean => !note.daily && !note.replaced
  const relations = named.filter(
    ({ note, relation }) =>
      isOffered(note) && !isReplacesRelation(relation) && !isReplacedByRelation(relation),
  )
  const written = edges.filter(({ from }) => from === center).map(({ relation }) => relation ?? '')
  const outgoing = relations
    .filter(({ isOut }) => isOut)
    .sort((left, right) => written.indexOf(left.relation) - written.indexOf(right.relation))
  for (const group of grouped(outgoing, ({ relation }) => relationKey(relation))) {
    for (const { note, relation } of group.slice(0, PER_RELATION)) {
      add(note, relation)
    }
  }

  const incoming = relations.filter(({ isOut }) => !isOut)
  const byType = grouped(
    incoming,
    ({ note, relation }) => `${relationKey(relation)}/${note.type ?? ''}`,
  )
  for (const group of byType) {
    const [latest] = group
    if (latest !== undefined) {
      const type = latest.note.type ?? 'note'
      const count = new Set(group.map(({ note }) => note.path)).size
      add(
        latest.note,
        count > 1 ? `latest ${type} of ${count}` : `${type}, with this as ${latest.relation}`,
      )
    }
  }

  for (const { note, relation } of ends) {
    if (relation === null && isOffered(note)) {
      add(note, 'linked in the text')
    }
  }
  return [...follow].slice(0, FOLLOW_LIMIT).map(([path, why]) => ({ path, why }))
}
