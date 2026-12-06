import { validateFolderName, type FolderTreeFolder } from '@kore/core'

/** One folder as a pick-list row (the Move to folder picker on Mac and iPhone). */
export interface FolderOption {
  /** Graph-relative path. */
  readonly path: string
  readonly name: string
  /** The parent folder's path, shown muted beside the name; `''` at the root. */
  readonly parent: string
}

/** A one-tap folder above a picker's tree, with what to say under its name. */
export interface SuggestedFolder extends FolderOption {
  /** Replaces the parent path under the name (a type's folder says how many of its notes live there). */
  readonly detail?: string
}

/** What the picker lists for a query. */
export interface FolderPick {
  /** The folders to show, in tree order. */
  readonly matches: readonly FolderOption[]
  /** The typed path when no folder has it yet: the picker offers to create it. */
  readonly newFolder: string | null
  /** Why the typed path can't be a folder (a segment starts with a dot…). */
  readonly problem: string | null
}

/**
 * Every folder below the root, depth first, alphabetical at each level as the
 * tree already is. `exclude` drops a folder and everything inside it: a
 * folder can't move into itself.
 */
export function flattenFolders(
  root: FolderTreeFolder,
  exclude: string | null = null,
): FolderOption[] {
  const out: FolderOption[] = []
  const walk = (folder: FolderTreeFolder): void => {
    for (const child of folder.folders) {
      if (exclude !== null && (child.path === exclude || child.path.startsWith(`${exclude}/`))) {
        continue
      }
      out.push({ path: child.path, name: child.name, parent: folder.path })
      walk(child)
    }
  }
  walk(root)
  return out
}

/** The folder path a query names: trimmed, without leading or trailing slashes. */
export function typedFolderPath(query: string): string {
  return query
    .trim()
    .replaceAll(/^\/+|\/+$/g, '')
    .replaceAll(/\s*\/\s*/g, '/')
}

/**
 * The folders whose path holds every word of `query` (case-insensitive), and
 * the typed path as a new folder when none has exactly that path and every
 * segment is a valid folder name.
 */
export function pickFolders(options: readonly FolderOption[], query: string): FolderPick {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean)
  const matches =
    words.length === 0
      ? options
      : rankMatches(
          options.filter((option) => {
            const haystack = option.path.toLowerCase()
            return words.every((word) => haystack.includes(word))
          }),
          words,
        )
  const typed = typedFolderPath(query)
  const exists = options.some((option) => option.path.toLowerCase() === typed.toLowerCase())
  if (typed === '' || exists) {
    return { matches, newFolder: null, problem: null }
  }
  const problem =
    typed
      .split('/')
      .map(validateFolderName)
      .find((message) => message !== null) ?? null
  return { matches, newFolder: problem === null ? typed : null, problem }
}

/**
 * Search results best first: a folder whose own name is the query, then one
 * whose name starts with it, then one whose name holds it, then one matched
 * only through its parents; shallower before deeper, and anything inside a
 * set-aside folder ({@link isSetAsideFolder}) after the rest. Ties keep tree
 * order, so `Projects` comes before `Projects/2024`.
 */
function rankMatches(matches: readonly FolderOption[], words: readonly string[]): FolderOption[] {
  const last = words.at(-1) ?? ''
  const score = (option: FolderOption): number => {
    const name = option.name.toLowerCase()
    const fit = name === last ? 0 : name.startsWith(last) ? 1 : name.includes(last) ? 2 : 3
    const depth = option.path.split('/').length
    const setAside = option.path.split('/').some(isSetAsideFolder) ? 1 : 0
    return setAside * 1000 + fit * 100 + Math.min(depth, 99)
  }
  return matches
    .map((option, order) => ({ option, order, score: score(option) }))
    .sort((a, b) => a.score - b.score || a.order - b.order)
    .map(({ option }) => option)
}

const SET_ASIDE_NAMES = new Set(['archive', 'archives', 'archived', 'archivio', 'old', 'trash'])

/**
 * A folder that holds what is set aside rather than worked in: an archive
 * (`Archive`, `archivio`, `old`…) or a system folder named with a leading
 * `_` or `.` (`_system`, `.obsidian`). The pickers list them after the rest,
 * never hide them: filing into an archive is still one search away.
 */
export function isSetAsideFolder(name: string): boolean {
  return name.startsWith('_') || name.startsWith('.') || SET_ASIDE_NAMES.has(name.toLowerCase())
}

/** One line of the folder tree as the pickers draw it while nothing is typed. */
export interface FolderTreeRow extends FolderOption {
  /** 0 for a folder at the vault root. */
  readonly depth: number
  readonly hasChildren: boolean
  readonly expanded: boolean
}

/**
 * The folder tree as visible rows: top-level folders first, a folder's
 * children only under an expanded folder. At each level set-aside folders
 * ({@link isSetAsideFolder}) sink below the rest, alphabetical otherwise as
 * the tree already is. `exclude` drops a folder and its subtree (a folder
 * can't move into itself).
 */
export function visibleFolderRows(
  root: FolderTreeFolder,
  expanded: ReadonlySet<string>,
  exclude: string | null = null,
): FolderTreeRow[] {
  const out: FolderTreeRow[] = []
  const children = (folder: FolderTreeFolder): FolderTreeFolder[] =>
    folder.folders
      .filter(
        (child) =>
          exclude === null || (child.path !== exclude && !child.path.startsWith(`${exclude}/`)),
      )
      .sort((a, b) => Number(isSetAsideFolder(a.name)) - Number(isSetAsideFolder(b.name)))
  const walk = (folder: FolderTreeFolder, depth: number): void => {
    for (const child of children(folder)) {
      const hasChildren = children(child).length > 0
      const open = hasChildren && expanded.has(child.path)
      out.push({
        path: child.path,
        name: child.name,
        parent: folder.path,
        depth,
        hasChildren,
        expanded: open,
      })
      if (open) {
        walk(child, depth + 1)
      }
    }
  }
  walk(root, 0)
  return out
}

/** Every folder above `path`, outermost first: what to expand so it shows. */
export function ancestorFolders(path: string): string[] {
  const parts = path.split('/')
  return parts.slice(0, -1).map((_, index) => parts.slice(0, index + 1).join('/'))
}

/** A folder path as a pick-list row: its last segment over its parent. */
export function folderOption(path: string): FolderOption {
  const slash = path.lastIndexOf('/')
  return slash === -1
    ? { path, name: path, parent: '' }
    : { path, name: path.slice(slash + 1), parent: path.slice(0, slash) }
}

/** How many suggestions the picker shows above the folder list. */
export const SUGGESTION_LIMIT = 3

/**
 * The picker's suggestions, in the order given (the note's type folders
 * first, then the latest destinations): the target's current folder, the
 * excluded folder's subtree and repeats dropped, at most
 * {@link SUGGESTION_LIMIT}. A suggested folder may not exist yet (a type's
 * home nobody filed into): moving there creates it.
 */
export function suggestFolders(
  candidates: readonly string[],
  current: string,
  exclude: string | null = null,
): FolderOption[] {
  const seen = new Set<string>()
  const out: FolderOption[] = []
  for (const path of candidates) {
    const key = path.toLowerCase()
    if (
      path === '' ||
      path === current ||
      seen.has(key) ||
      (exclude !== null && (path === exclude || path.startsWith(`${exclude}/`)))
    ) {
      continue
    }
    seen.add(key)
    out.push(folderOption(path))
    if (out.length === SUGGESTION_LIMIT) {
      break
    }
  }
  return out
}
