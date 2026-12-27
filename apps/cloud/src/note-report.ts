import { TAGS_DIR } from '@kore/core/graph/paths'
import { getVaultLayout } from '@kore/core/graph/vault-layout'
import { parseFrontmatter } from '@kore/core/markdown/frontmatter'
import {
  type FieldLink,
  linkIssue,
  linksIn,
  readValues,
  valueIssues,
} from '@kore/core/tags/field-values'
import {
  fieldsOf,
  leadingTypes,
  type TypeDefinitions,
  typeOfOldTag,
  typesAmong,
} from '@kore/core/tags/type-contract'
import { reachedNotes, type TypedNote, withMembership } from './field-links'
import type { NoteStore } from './store'

/**
 * Where notes and the vault's types disagree, for a person or an agent to
 * mend: nothing here writes. A wrong value or link is a defect; an old type
 * name or several types are an old form, which was fine when it was written.
 */

/** One thing to look at in a note. */
export interface NoteFinding {
  readonly path: string
  readonly kind: 'defect' | 'old_form'
  readonly field: string
  readonly problem: string
  readonly proposal: string
}

/** One page of the report. */
export interface NoteReport {
  readonly checked: number
  readonly findings: readonly NoteFinding[]
  /** Notes with no type at all, which the user may well have meant. */
  readonly untyped: readonly string[]
  /** Where the next page starts; null after the last note. */
  readonly nextCursor: string | null
}

/** Which notes to look at. */
export interface ReportScope {
  /** Only notes in this folder; '' for the whole vault. */
  readonly folder: string
  /** Folders to leave out. */
  readonly skip: readonly string[]
  /** The path the last page ended at. */
  readonly after: string
  readonly limit: number
}

/** Links looked up per page; a note with more has a page of its own. */
const LINKS_PER_PAGE = 120

/** A note as the report reads it. */
interface ReadNote {
  readonly path: string
  readonly findings: readonly NoteFinding[]
  readonly links: readonly FieldLink[]
  readonly isUntyped: boolean
}

function readNote(types: TypeDefinitions, { note, path, tags }: TypedNote): ReadNote {
  const { data, warning } = parseFrontmatter(note.frontmatter)
  if (warning !== undefined) {
    const finding = {
      path,
      kind: 'defect' as const,
      field: 'frontmatter',
      problem: 'is not valid YAML, so Kore reads none of its properties',
      proposal: `fix it by hand: ${warning}`,
    }
    return { path, findings: [finding], links: [], isUntyped: false }
  }
  const noteTypes = typesAmong(types, tags)
  const old = tags.flatMap((tag) => {
    const meant = typeOfOldTag(types, tag)
    const problem = `${tag} is not how this vault names the type`
    return meant === undefined ? [] : [{ problem, proposal: `replace it with ${meant.name}` }]
  })
  const leading = leadingTypes(types, noteTypes).map(({ name }) => name)
  const several =
    leading.length < 2
      ? []
      : [
          {
            problem: `the note is of several types: ${leading.join(', ')}`,
            proposal: 'ask the user which one it is, if one is enough',
          },
        ]
  const fields = fieldsOf(noteTypes)
  const values = readValues(fields, data)
  return {
    path,
    findings: [
      ...[...old, ...several].map((form) => ({
        path,
        kind: 'old_form' as const,
        field: 'tags',
        ...form,
      })),
      ...valueIssues(fields, values).map(({ field, problem, expected }) => ({
        path,
        kind: 'defect' as const,
        field,
        problem,
        proposal: `set it to ${expected}`,
      })),
    ],
    links: linksIn(fields, values),
    isUntyped: noteTypes.length === 0 && old.length === 0 && note.daily === null,
  }
}

/** The notes from the start of `notes` whose links fit one page: at least one note. */
function withinLinks(notes: readonly ReadNote[]): readonly ReadNote[] {
  let links = 0
  const cut = notes.findIndex((note) => (links += note.links.length) > LINKS_PER_PAGE)
  return cut === -1 ? notes : notes.slice(0, Math.max(cut, 1))
}

/** Hold one page of notes against the vault's types. */
export async function noteReport(store: NoteStore, scope: ReportScope): Promise<NoteReport> {
  const { folder, skip, after, limit } = scope
  const [types, page] = await Promise.all([
    store.tags.types(),
    store.links.page(folder, after, limit, [TAGS_DIR, getVaultLayout().templatesFolder, ...skip]),
  ])
  const read = (await withMembership(store, types, page)).map((note) => readNote(types, note))
  const shown = withinLinks(read)
  const reached = await reachedNotes(
    store,
    types,
    shown.flatMap(({ links }) => links),
  )
  const linkFindings = shown.flatMap(({ path, links }) =>
    links.flatMap((link) => {
      const issue = linkIssue(types, link, reached(link))
      if (issue === null) {
        return []
      }
      const { field, problem, expected, alternatives = [] } = issue
      const proposal = alternatives.length === 0 ? expected : `one of ${alternatives.join(', ')}`
      return [{ path, kind: 'defect' as const, field, problem, proposal }]
    }),
  )
  const isLast = page.length < limit && shown.length === read.length
  return {
    checked: shown.length,
    findings: [...shown.flatMap(({ findings }) => findings), ...linkFindings],
    untyped: shown.filter(({ isUntyped }) => isUntyped).map(({ path }) => path),
    nextCursor: isLast ? null : (shown.at(-1)?.path ?? null),
  }
}
