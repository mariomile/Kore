import { z } from 'zod'
import { parseDailyFormat, type DailyFormatPart } from './daily-format'

export { parseDailyFormat } from './daily-format'

/**
 * Where an open vault keeps the files Kore has conventions for. Kore's own
 * layout is the default; a vault Obsidian already manages carries its own in
 * `.obsidian/*.json`, and Kore adopts it read-only so the two apps agree on
 * where today's daily note and a pasted image live.
 *
 * Module state on purpose: the daily-path helpers in `paths.ts` are pure,
 * synchronous, and called from everywhere (indexing, routing, capture), and
 * the layout is a per-graph fact fixed at open time — threading it through
 * every caller would buy nothing a graph switch doesn't already reset.
 */
export interface VaultLayout {
  /** Graph-relative daily-note folder (`''` is the vault root). */
  readonly dailyFolder: string
  /**
   * Daily-note filename pattern in moment tokens (`YYYY`, `MM`, `MMMM`, `DD`,
   * `Do`, `dddd`…; see {@link parseDailyFormat}). May hold `/`.
   */
  readonly dailyFormat: string
  /**
   * Graph-relative template today's daily starts from. Kore's own
   * `templates/daily.md` loses its frontmatter on the way in; a vault's
   * Obsidian template is copied whole, frontmatter included, as Obsidian does.
   */
  readonly dailyTemplate: string
  /**
   * Graph-relative folder pasted and dropped files land in, and the first
   * place a bare `![[name.png]]` is looked up. `null` keeps Kore's `assets/`.
   */
  readonly attachmentFolder: string | null
  /** Graph-relative folder new notes are created in (`''` is the vault root). */
  readonly newNoteFolder: string
  /**
   * How a new note's filename derives from its title: Kore's lowercase
   * `slug` (`meeting-notes.md`) or the `title` itself (`Meeting Notes.md`),
   * as Obsidian names files.
   */
  readonly noteFileNames: 'slug' | 'title'
  /**
   * Graph-relative folder whose notes are templates: listed by the insert
   * picker, indexed as their own kind and kept off note surfaces (search,
   * All notes, tasks, graph). Never the vault root.
   */
  readonly templatesFolder: string
  /**
   * Moment format `{{date}}` and `{{time}}` expand to in a template, as the
   * vault's Obsidian Templates settings declare. `null` keeps the user's
   * Kore date and time format settings.
   */
  readonly templateDateFormat: string | null
  readonly templateTimeFormat: string | null
  /**
   * The vault carries Obsidian settings (`.obsidian/daily-notes.json`,
   * `app.json` or `templates.json`), so it is shared with Obsidian and may hold plugin syntax
   * Kore doesn't render (the compatibility report).
   */
  readonly obsidian: boolean
  /**
   * Where the daily folder and format came from: Kore's own default, the
   * vault's Obsidian settings, the daily files Kore found in the vault, or
   * the user (Settings → Daily notes). Both of the last two live in
   * `.kore.json`, so every device and the CLI agree.
   */
  readonly dailySource: DailySource
}

/** Where a layout's daily folder and format came from; see {@link VaultLayout.dailySource}. */
export type DailySource = 'kore' | 'obsidian' | 'files' | 'custom'

/** A daily-note folder (`''` is the vault root) and filename format. */
export interface DailySetup {
  readonly folder: string
  readonly format: string
}

/** Kore's own layout: `daily/YYYY-MM-DD.md`, `notes/<slug>.md`, attachments under `assets/`. */
export const DEFAULT_VAULT_LAYOUT: VaultLayout = {
  dailyFolder: 'daily',
  dailyFormat: 'YYYY-MM-DD',
  dailyTemplate: 'templates/daily.md',
  attachmentFolder: null,
  newNoteFolder: 'notes',
  noteFileNames: 'slug',
  templatesFolder: 'templates',
  templateDateFormat: null,
  templateTimeFormat: null,
  obsidian: false,
  dailySource: 'kore',
}

let activeLayout: VaultLayout = DEFAULT_VAULT_LAYOUT

/** The layout of the open graph (Kore's default until one is loaded). */
export function getVaultLayout(): VaultLayout {
  return activeLayout
}

const layoutListeners = new Set<(layout: VaultLayout) => void>()

/** Install the open graph's layout. Call before anything indexes or routes. */
export function setVaultLayout(layout: VaultLayout): void {
  activeLayout = layout
  for (const listener of layoutListeners) {
    listener(layout)
  }
}

/** Hear every layout installed from now on; returns the unsubscribe. */
export function onVaultLayoutChange(listener: (layout: VaultLayout) => void): () => void {
  layoutListeners.add(listener)
  return () => layoutListeners.delete(listener)
}

/**
 * Whether the layout comes from the vault's own settings (`.obsidian/`, or
 * a daily setup the user chose in `.kore.json`), so it may be published for
 * other devices. A vault filled by Kore Cloud has neither (hidden files never
 * sync): its layout is defaults, or guessed from note files, and must never
 * replace the real one.
 */
export function isVaultOwnLayout(layout: VaultLayout): boolean {
  return layout.obsidian || layout.dailySource === 'custom'
}

/**
 * A stable fingerprint of everything in the layout that changes what the
 * index derives from a path (which files are dailies, and their dates, and
 * whether the filename stem is the note's name).
 * Empty for Kore's default, so existing indexes stay current.
 */
export function vaultLayoutIndexKey(layout: VaultLayout = activeLayout): string {
  const parts: string[] = []
  if (
    layout.dailyFolder !== DEFAULT_VAULT_LAYOUT.dailyFolder ||
    layout.dailyFormat !== DEFAULT_VAULT_LAYOUT.dailyFormat
  ) {
    parts.push(`daily=${layout.dailyFolder}/${layout.dailyFormat}`)
  }
  if (layout.templatesFolder !== DEFAULT_VAULT_LAYOUT.templatesFolder) {
    parts.push(`templates=${layout.templatesFolder}`)
  }
  // Title-named files make the filename stem the note's name (link claims).
  if (layout.noteFileNames !== DEFAULT_VAULT_LAYOUT.noteFileNames) {
    parts.push(`files=${layout.noteFileNames}`)
  }
  return parts.join(';')
}

/** Normalize a vault-relative folder: trims slashes; `null` when it is unsafe. */
function normalizeFolder(folder: string): string | null {
  const trimmed = folder.trim().replaceAll(/^\/+|\/+$/g, '')
  if (trimmed === '') {
    return ''
  }
  if (trimmed.includes('\\')) {
    return null
  }
  const safe = trimmed
    .split('/')
    .every((segment) => segment !== '' && segment !== '..' && !segment.startsWith('.'))
  return safe ? trimmed : null
}

/**
 * The format's literals can spell path segments too (`[../]YYYY`): the
 * formatted path must stay as safe as the folder. Date fields spell only
 * digits and letters, never a segment, so one placeholder checks every date.
 */
function isSafeDailyPath(folder: string, parts: readonly DailyFormatPart[]): boolean {
  const name = parts.map((part) => (part.kind === 'literal' ? part.text : 'x1')).join('')
  const sample = folder === '' ? name : `${folder}/${name}`
  return normalizeFolder(sample) === sample
}

/**
 * Why a daily folder and format can't name the vault's daily notes, or
 * `null` when they can. The folder must stay inside the vault and visible;
 * the format must spell one file per day.
 */
export function dailySetupProblem({ folder, format }: DailySetup): string | null {
  const normalized = normalizeFolder(folder)
  if (normalized === null) {
    return 'Use a folder inside the vault, without .. or hidden folders.'
  }
  const parts = parseDailyFormat(format.trim())
  if (parts === null) {
    return 'Include YYYY, a month (MM, M, MMMM or MMM) and a day (DD, D or Do); text in [brackets] is kept as written.'
  }
  return isSafeDailyPath(normalized, parts) ? null : 'The file name can’t leave the folder.'
}

/** `layout` with its dailies at `setup`, or `layout` unchanged when `setup` is unusable. */
export function withDailySetup(
  layout: VaultLayout,
  setup: DailySetup,
  source: DailySource,
): VaultLayout {
  if (dailySetupProblem(setup) !== null) {
    return layout
  }
  return {
    ...layout,
    dailyFolder: normalizeFolder(setup.folder) ?? '',
    dailyFormat: setup.format.trim(),
    dailySource: source,
  }
}

/** `.obsidian/daily-notes.json` — Obsidian omits keys left at their defaults. */
const obsidianDailyNotesSchema = z.object({
  folder: z.string().optional(),
  format: z.string().optional(),
  template: z.string().optional(),
})

/** The `.obsidian/app.json` keys Kore reads. */
const obsidianAppSchema = z.object({
  attachmentFolderPath: z.string().optional(),
  newFileLocation: z.string().optional(),
  newFileFolderPath: z.string().optional(),
})

/** `.obsidian/templates.json` — the core Templates plugin's settings. */
const obsidianTemplatesSchema = z.object({
  folder: z.string().optional(),
  dateFormat: z.string().optional(),
  timeFormat: z.string().optional(),
})

/** `.obsidian/plugins/templater-obsidian/data.json` — the Templater plugin's settings. */
const templaterSchema = z.object({
  templates_folder: z.string().optional(),
})

/**
 * The Periodic Notes community plugin's daily settings, in either shape it
 * has shipped: 0.x keeps one `daily` block, 1.x keeps calendar sets with a
 * `day` block (and `templatePath`). Obsidian omits keys left at defaults.
 */
const periodicDailySchema = z.object({
  enabled: z.boolean().optional(),
  folder: z.string().optional(),
  format: z.string().optional(),
  template: z.string().optional(),
  templatePath: z.string().optional(),
})
const periodicNotesSchema = z.object({
  daily: periodicDailySchema.optional(),
  activeCalendarSet: z.string().optional(),
  calendarSets: z
    .array(
      z.object({
        id: z.string().optional(),
        day: periodicDailySchema.optional(),
      }),
    )
    .optional(),
})

/** `.obsidian/community-plugins.json`: the ids of the enabled community plugins. */
const communityPluginsSchema = z.array(z.string())

/** The raw `.obsidian` files {@link vaultLayoutFromObsidian} reads; `null` when absent. */
export interface ObsidianConfigFiles {
  readonly dailyNotes: string | null
  readonly app: string | null
  /** Optional: a host that predates `templates.json` reading omits it. */
  readonly templates?: string | null
  /** Templater's `data.json`. Optional: a host that predates reading it omits it. */
  readonly templater?: string | null
  /** Periodic Notes' `data.json`. Optional, like `templater`. */
  readonly periodicNotes?: string | null
  /** `community-plugins.json`, which says whether Periodic Notes is on. Optional, like `templater`. */
  readonly communityPlugins?: string | null
}

/**
 * The daily settings that drive "today" in the vault: Periodic Notes' daily
 * block when that plugin is enabled and its daily notes are on (it takes the
 * command over from the core plugin), otherwise `daily-notes.json`. Both use
 * the same keys; `null` when neither is present.
 */
function obsidianDailySettings(
  files: ObsidianConfigFiles,
): z.infer<typeof obsidianDailyNotesSchema> | null {
  const enabled = parseJson(files.communityPlugins ?? null, communityPluginsSchema)
  const periodic = enabled?.includes('periodic-notes')
    ? parseJson(files.periodicNotes ?? null, periodicNotesSchema)
    : null
  const sets = periodic?.calendarSets ?? []
  const day =
    (sets.find((set) => set.id === periodic?.activeCalendarSet) ?? sets[0])?.day ?? periodic?.daily
  if (day?.enabled === true) {
    return {
      folder: day.folder,
      format: day.format,
      template: day.templatePath ?? day.template,
    }
  }
  return parseJson(files.dailyNotes, obsidianDailyNotesSchema)
}

function parseJson<T>(source: string | null, schema: z.ZodType<T>): T | null {
  if (source === null) {
    return null
  }
  try {
    const parsed = schema.safeParse(JSON.parse(source))
    return parsed.success ? parsed.data : null
  } catch {
    return null
  }
}

/**
 * The layout an Obsidian vault declares. Each setting is adopted only when
 * its file is present and the value is usable, so a vault without
 * `.obsidian/` (or with a malformed file) keeps Kore's own layout:
 *
 * - `daily-notes.json` → daily folder, filename format and template, with
 *   Obsidian's own defaults (vault root, `YYYY-MM-DD`) for the keys it omits;
 *   the Periodic Notes plugin's daily settings instead when it is enabled
 *   and runs the vault's daily notes;
 * - `app.json` `attachmentFolderPath` → the attachment folder, when it names
 *   a fixed folder (`./`-relative "next to the note" settings and the vault
 *   root keep `assets/`);
 * - `app.json` itself → new notes are named after their title, as Obsidian
 *   names them, and land in `newFileFolderPath` when `newFileLocation` is
 *   `folder` (the vault root for `root`; Obsidian's "same folder as the
 *   current file" has no fixed answer, so it keeps `notes/`);
 * - `templates.json` → the templates folder (a vault-root setting keeps
 *   `templates/`: every note would become a template) and the formats
 *   `{{date}}` and `{{time}}` expand to;
 * - Templater's `data.json` `templates_folder` → the templates folder when
 *   `templates.json` names none, so a Templater-only vault's templates
 *   (`<% tp.file.title %>`) stay out of the note list and search.
 */
export function vaultLayoutFromObsidian(files: ObsidianConfigFiles): VaultLayout {
  let layout: VaultLayout = {
    ...DEFAULT_VAULT_LAYOUT,
    obsidian:
      files.dailyNotes !== null ||
      files.app !== null ||
      (files.templates ?? null) !== null ||
      (files.templater ?? null) !== null ||
      (files.periodicNotes ?? null) !== null,
  }
  const daily = obsidianDailySettings(files)
  if (daily !== null) {
    const format = (daily.format ?? '').trim() || 'YYYY-MM-DD'
    layout = withDailySetup(layout, { folder: daily.folder ?? '', format }, 'obsidian')
    const template = normalizeFolder(daily.template ?? '')
    if (template !== null && template !== '') {
      layout = {
        ...layout,
        dailyTemplate: template.endsWith('.md') ? template : `${template}.md`,
      }
    }
  }
  const app = parseJson(files.app, obsidianAppSchema)
  if (app !== null) {
    layout = { ...layout, noteFileNames: 'title' }
    const newFolder =
      app.newFileLocation === 'root'
        ? ''
        : app.newFileLocation === 'folder'
          ? normalizeFolder(app.newFileFolderPath ?? '')
          : null
    if (newFolder !== null) {
      layout = { ...layout, newNoteFolder: newFolder }
    }
  }
  // Templater's folder first, so the core plugin's setting wins when both
  // name one: the core folder is the one Kore's own template insert lists.
  const templater = parseJson(files.templater ?? null, templaterSchema)
  const templaterFolder = normalizeFolder(templater?.templates_folder ?? '')
  if (templaterFolder !== null && templaterFolder !== '') {
    layout = { ...layout, templatesFolder: templaterFolder }
  }
  const templates = parseJson(files.templates ?? null, obsidianTemplatesSchema)
  if (templates !== null) {
    const folder = normalizeFolder(templates.folder ?? '')
    if (folder !== null && folder !== '') {
      layout = { ...layout, templatesFolder: folder }
    }
    const dateFormat = templates.dateFormat?.trim() ?? ''
    const timeFormat = templates.timeFormat?.trim() ?? ''
    layout = {
      ...layout,
      templateDateFormat: dateFormat === '' ? 'YYYY-MM-DD' : dateFormat,
      templateTimeFormat: timeFormat === '' ? 'HH:mm' : timeFormat,
    }
  }
  const attachments = app?.attachmentFolderPath?.trim() ?? ''
  if (attachments !== '' && !attachments.startsWith('./') && attachments !== '.') {
    const folder = normalizeFolder(attachments)
    if (folder !== null && folder !== '') {
      layout = { ...layout, attachmentFolder: folder }
    }
  }
  return layout
}
