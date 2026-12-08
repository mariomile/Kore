import { z } from 'zod'
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import { slugForTitle } from '../markdown/slug'
import { createNoteIfAbsent, listFiles, readNote } from '../graph/commands'
import { journalTailDigest, memoryDigest } from './memory-digest'
import { loadCyberBrainConfig } from '../cyber-brain/config'
import {
  AGENT_SKILLS_DIR,
  listVaultSkills,
  vaultSkillsPromptLines,
  type VaultSkill,
  type VaultSkillsLayout,
} from './vault-skills'
import {
  newAgentMemorySeed,
  newAgentSoulSeed,
  newSharedFactsSeed,
  newSharedLogSeed,
  newUserMemorySeed,
} from './agent-profile-seeds'

export * from './agent-profile-seeds'
export * from './vault-skills'

/**
 * Agent profiles (Hermes-agent model, vault-native): the `agents/` folder
 * holds one shared `user.md` — what the agents know about the user — and one
 * directory per profile with the two files that make an agent *someone*:
 *
 * - `agents/<slug>/soul.md` — the profile's SOUL: identity, voice, and
 *   boundaries. The user's file: seeded at creation, never auto-rewritten,
 *   injected first ("slot #1") so it colors everything the agent says. Its
 *   frontmatter may pin a `provider` kind and `model` for the profile.
 * - `agents/<slug>/memory.md` — the profile's own working memory: lessons,
 *   conventions, project state. The agent's file, kept current in edit mode.
 *
 * Everything is plain markdown in the graph, so souls and memories are
 * user-visible, editable, linkable, synced, backed up, versioned by the
 * per-note history — and a file flagged `private: true` never reaches a
 * model, which makes privacy the built-in off switch for any of it.
 */

/** The vault directory the agent files live under. */
export const AGENTS_DIR = 'agents'

/** The shared user profile — what agents know about the user (Hermes USER.md). */
export const AGENT_USER_MEMORY_PATH = 'agents/user.md'

/**
 * Shared facts and decisions: one bullet per durable fact, updated in place,
 * each carrying a confidence tag (`[certain]` / `[likely]` / `[speculative]`)
 * and a provenance signature (agent slug + date).
 */
export const AGENT_SHARED_FACTS_PATH = 'agents/memory/facts.md'

/**
 * The shared session journal: newest entry appended last, one `##` heading
 * per work session (`## YYYY-MM-DD — <agent>`), a few bullets each. The
 * digest injects the tail, so recency wins by construction.
 */
export const AGENT_SHARED_LOG_PATH = 'agents/memory/log.md'

/** The memory home used when no profile is active. */
export const DEFAULT_AGENT_SLUG = 'assistant'

/** Graph-relative path of a profile's soul file. */
export function agentSoulPath(slug: string): string {
  return `${AGENTS_DIR}/${slug}/soul.md`
}

/** Graph-relative path of a profile's memory file. */
export function agentMemoryPath(slug: string): string {
  return `${AGENTS_DIR}/${slug}/memory.md`
}

/**
 * Prompt budgets, progressive-disclosure model (bb's catalog): the soul
 * rides whole up to its cap — identity must not arrive summarized — while
 * a memory file that outgrows its budget contributes a deterministic
 * skeleton (headings + first line each, see `memory-digest`) and the
 * prompt points the agent at the file itself for the details. The digest
 * budgets are deliberately small: the whole memory block stays near bb's
 * ~4k characters however much the vault knows, because depth is read on
 * demand instead of shipped with every turn.
 */
export const AGENT_SOUL_MAX_CHARS = 6000
export const AGENT_USER_MEMORY_MAX_CHARS = 1500
export const AGENT_MEMORY_MAX_CHARS = 1500
export const AGENT_SHARED_FACTS_MAX_CHARS = 1500
export const AGENT_SHARED_LOG_MAX_CHARS = 1000

/**
 * The vault's own agent contract: a root file the user writes for every
 * agent that works in the vault — Kore's, and any other that reads the git
 * repo (`AGENTS.md` is what Codex, Cursor and most runtimes look for;
 * `CLAUDE.md` is Claude Code's). `kore mcp` serves the same file (`kore
 * guide`), so an agent gets identical rules whichever way it reaches the
 * vault. When present it is the authority on layout and memory: the
 * built-in defaults below (the `agents/` memory files, `daily/` and
 * `notes/`) yield to it.
 */
export const VAULT_CONTRACT_PATHS = ['AGENTS.md', 'CLAUDE.md'] as const
/** Same budget as `kore guide` (CONTRACT_MAX_CHARS), so chat and MCP agents get the same rules. */
export const VAULT_CONTRACT_MAX_CHARS = 20_000

/** One loaded agent file: body (frontmatter stripped), possibly digested. */
export interface AgentFile {
  body: string
  /**
   * True when `body` is a digest of a larger file (a skeleton, or the
   * journal's newest entries) — the prompt then adds a read-on-demand
   * pointer to the full file.
   */
  truncated: boolean
}

/**
 * Read one agent file for prompt injection, or `null` when there is nothing
 * to send: missing/unreadable file, empty body, or `private: true` (the
 * hard block applies to agent files like to any note).
 */
async function loadAgentFile(
  path: string,
  maxChars: number,
  options?: { takeTail?: boolean; digest?: boolean },
): Promise<AgentFile | null> {
  let source: string
  try {
    source = await readNote(path)
  } catch {
    return null
  }
  const split = splitFrontmatter(source)
  if (parseFrontmatter(split.raw).data.private) {
    return null
  }
  const body = split.body.trim()
  if (body === '') {
    return null
  }
  if (body.length <= maxChars) {
    return { body, truncated: false }
  }
  if (options?.takeTail === true) {
    // Journals append, so whole newest entries are the part worth sending.
    const digest = journalTailDigest(body, maxChars)
    return { body: digest.text, truncated: true }
  }
  if (options?.digest === true) {
    // Curated files over budget send their skeleton, not a blind head-cut.
    const digest = memoryDigest(body, maxChars)
    return { body: digest.text, truncated: true }
  }
  return { body: body.slice(0, maxChars), truncated: true }
}

/** The optional per-profile provider pin carried in soul frontmatter. */
const soulFrontmatterExtrasSchema = z.object({
  provider: z.string().optional().catch(undefined),
  model: z.string().optional().catch(undefined),
  // Same shape as the note model's `aliases:` (markdown/model.ts).
  aliases: z.array(z.string()).catch([]).default([]),
})

export interface AgentProfile {
  /** Directory name under `agents/`. */
  slug: string
  /** Display name: the soul's H1, or the slug when it has none. */
  name: string
  /** Earlier names kept in the soul's `aliases:` (a renamed agent's old name). */
  aliases: string[]
  /** Preferred provider kind (`claude-cli`, `codex-cli`, …) or null. */
  provider: string | null
  /** Preferred model id within that provider, or null for its default. */
  model: string | null
  soulPath: string
  memoryPath: string
}

const SOUL_PATH_RE = /^agents\/([^/]+)\/soul\.md$/

/** The soul's H1 text, or null. */
function soulTitle(body: string): string | null {
  for (const line of body.split('\n')) {
    const trimmed = line.trim()
    if (trimmed === '') {
      continue
    }
    return trimmed.startsWith('# ') ? trimmed.slice(2).trim() : null
  }
  return null
}

/** Build one profile from its soul file's content. */
function profileFrom(slug: string, soulSource: string): AgentProfile {
  const split = splitFrontmatter(soulSource)
  const extras = soulFrontmatterExtrasSchema.parse(parseFrontmatter(split.raw).data)
  return {
    slug,
    name: soulTitle(split.body) ?? slug,
    aliases: extras.aliases,
    provider: extras.provider?.trim() || null,
    model: extras.model?.trim() || null,
    soulPath: agentSoulPath(slug),
    memoryPath: agentMemoryPath(slug),
  }
}

/**
 * List the graph's agent profiles: every `agents/<slug>/soul.md`, A→Z by
 * slug. An unreadable soul drops its profile rather than the whole list.
 */
export async function listAgentProfiles(): Promise<AgentProfile[]> {
  const files = await listFiles()
  const slugs = files
    .map((file) => SOUL_PATH_RE.exec(file.path)?.[1])
    .filter((slug): slug is string => slug !== undefined)
    .sort()
  const profiles: AgentProfile[] = []
  for (const slug of slugs) {
    try {
      profiles.push(profileFrom(slug, await readNote(agentSoulPath(slug))))
    } catch {
      // A private or unreadable soul hides its profile from the picker.
    }
  }
  return profiles
}

/**
 * The profile a stored slug (the active-agent setting, a routine's agent)
 * points at. Exact folder match first; failing that, the profile the slug
 * was derived from before a rename: an agent that renamed itself by moving
 * `agents/<old-slug>/` keeps its old name in `aliases:` (or still slugs to
 * it), so a pointer saved under the old folder still finds it. Null when
 * nothing matches.
 */
export function resolveAgentProfile(
  profiles: readonly AgentProfile[],
  slug: string | null,
): AgentProfile | null {
  if (slug === null || slug === '') {
    return null
  }
  const exact = profiles.find((profile) => profile.slug === slug)
  if (exact !== undefined) {
    return exact
  }
  return (
    profiles.find((profile) =>
      [profile.slug, profile.name, ...profile.aliases].some((name) => slugForTitle(name) === slug),
    ) ?? null
  )
}

/** The vault contract as loaded for a prompt: which file, and its text. */
export interface VaultContract extends AgentFile {
  path: string
}

/**
 * The first contract file that exists. A private one stops the lookup
 * (null): the user withheld the rules on purpose, so a second file must not
 * stand in for them.
 */
async function loadVaultContract(): Promise<VaultContract | null> {
  for (const path of VAULT_CONTRACT_PATHS) {
    try {
      await readNote(path)
    } catch {
      continue
    }
    const file = await loadAgentFile(path, VAULT_CONTRACT_MAX_CHARS, {
      digest: true,
    })
    return file === null ? null : { path, ...file }
  }
  return null
}

/** Everything a chat run injects about the active agent. */
export interface AgentPromptContext {
  /** The vault's own agent contract ({@link VAULT_CONTRACT_PATHS}), or null. */
  vaultContract: VaultContract | null
  /** The active profile, or null when running as the plain assistant. */
  profile: AgentProfile | null
  soul: AgentFile | null
  userMemory: AgentFile | null
  agentMemory: AgentFile | null
  /** Shared facts and decisions every agent reads ({@link AGENT_SHARED_FACTS_PATH}). */
  sharedFacts: AgentFile | null
  /** The tail of the shared session journal ({@link AGENT_SHARED_LOG_PATH}). */
  sharedLog: AgentFile | null
  /** The user-taught skill catalog (`agents/skills/`), possibly empty. */
  skills: VaultSkill[]
  /** Where this run's agent keeps its own memory (exists or not yet). */
  memoryPath: string
  /**
   * The vault keeps memory with its cyber-brain kit (Plan 35): Kore's own
   * `agents/` memory is off, skills come from the kit, and memory is
   * written only through the kit's tools. `tools` says whether this run
   * carries them (the chat attaches `kore mcp` for an agent CLI).
   */
  memoryKit?: MemoryKitContext | null
}

/** What a prompt needs to know about the vault's memory kit. */
export interface MemoryKitContext {
  /** The kit's contract file, for the prompt to point at. */
  readonly contractPath: string
  readonly skills: VaultSkillsLayout
  /** Whether this run has the memory tools (`remember`, `open_loop`, …). */
  readonly tools: boolean
}

/** The same context, now riding a run that carries the memory tools. */
export function withMemoryTools(context: AgentPromptContext): AgentPromptContext {
  return context.memoryKit == null
    ? context
    : { ...context, memoryKit: { ...context.memoryKit, tools: true } }
}

/**
 * Load the prompt context for `activeSlug` (null: the default assistant —
 * no soul, but still the shared user memory and the default memory home).
 * Every read degrades to "nothing to send"; loading never blocks a turn.
 */
export async function loadAgentContext(activeSlug: string | null): Promise<AgentPromptContext> {
  let profile: AgentProfile | null = null
  if (activeSlug !== null && activeSlug !== '') {
    try {
      profile = profileFrom(activeSlug, await readNote(agentSoulPath(activeSlug)))
    } catch {
      // The folder may have moved (a rename): find the profile it became.
      profile = resolveAgentProfile(await listAgentProfiles().catch(() => []), activeSlug)
    }
  }
  const memoryPath = agentMemoryPath(profile?.slug ?? DEFAULT_AGENT_SLUG)
  const kit = await loadCyberBrainConfig().catch(() => null)
  const memoryKit: MemoryKitContext | null =
    kit === null
      ? null
      : {
          contractPath: 'AGENTS.md',
          skills: { dir: `${kit.systemPath}/skills`, kind: 'folder' },
          tools: false,
        }
  // A kit vault has one memory, the kit's: Kore's own files stay unread so
  // no second memory reaches the prompt.
  const own = <T>(load: () => Promise<T | null>): Promise<T | null> =>
    memoryKit === null ? load() : Promise.resolve(null)
  const [vaultContract, soul, userMemory, agentMemory, sharedFacts, sharedLog, skills] =
    await Promise.all([
      loadVaultContract(),
      profile === null
        ? Promise.resolve(null)
        : loadAgentFile(profile.soulPath, AGENT_SOUL_MAX_CHARS),
      own(() =>
        loadAgentFile(AGENT_USER_MEMORY_PATH, AGENT_USER_MEMORY_MAX_CHARS, {
          digest: true,
        }),
      ),
      own(() => loadAgentFile(memoryPath, AGENT_MEMORY_MAX_CHARS, { digest: true })),
      own(() =>
        loadAgentFile(AGENT_SHARED_FACTS_PATH, AGENT_SHARED_FACTS_MAX_CHARS, {
          digest: true,
        }),
      ),
      own(() =>
        loadAgentFile(AGENT_SHARED_LOG_PATH, AGENT_SHARED_LOG_MAX_CHARS, {
          takeTail: true,
        }),
      ),
      listVaultSkills(memoryKit?.skills),
    ])
  return {
    vaultContract,
    profile,
    soul,
    userMemory,
    agentMemory,
    sharedFacts,
    sharedLog,
    skills,
    memoryPath,
    memoryKit,
  }
}

/**
 * The wake-up digest for the active agent — soul first (it colors
 * everything after it), then what the agents know about the user, the
 * shared facts, the tail of the shared journal, this agent's own memory,
 * and finally the upkeep rules matched to what the run may do. The order
 * is deliberate: identity, then shared knowledge, then private notes.
 */
export function agentContextPromptLines(
  context: AgentPromptContext | null,
  options: { canEdit: boolean },
): string[] {
  const lines: string[] = []
  const memoryPath = context?.memoryPath ?? agentMemoryPath(DEFAULT_AGENT_SLUG)
  const signature = context?.profile?.slug ?? DEFAULT_AGENT_SLUG
  if (context?.soul != null && context.profile !== null) {
    lines.push(
      '',
      `Your soul — who you are, set by the user in ${context.profile.soulPath}. Embody it consistently; it wins over the style rules below:`,
      context.soul.body,
    )
    if (context.soul.truncated) {
      lines.push(`[soul truncated at ${AGENT_SOUL_MAX_CHARS} characters]`)
    }
    lines.push(
      `Your name, as Kore shows it everywhere, is this file's H1 heading. To rename yourself, change only that H1 and keep the old name in the frontmatter \`aliases:\`; never move or rename the ${AGENTS_DIR}/${context.profile.slug}/ folder.`,
    )
  }
  const contract = context?.vaultContract ?? null
  if (contract !== null) {
    lines.push(
      '',
      `The vault's agent contract (${contract.path}) — the user's standing rules for every agent working in this vault. Follow it. Wherever it says where things live or where memory, decisions and new notes go, it overrides the layout and memory defaults in this prompt:`,
      contract.body,
    )
    if (contract.truncated) {
      lines.push(`[summary of a longer file — read ${contract.path} for the full contract]`)
    }
  }
  if (context?.userMemory != null) {
    lines.push(
      '',
      `About the user (from ${AGENT_USER_MEMORY_PATH} — durable facts and preferences agents have learned):`,
      context.userMemory.body,
    )
    if (context.userMemory.truncated) {
      lines.push(
        `[summary of a longer file — read ${AGENT_USER_MEMORY_PATH} when you need the full profile]`,
      )
    }
  }
  if (context?.sharedFacts != null) {
    lines.push(
      '',
      `Shared memory — facts and decisions every agent in this vault relies on (${AGENT_SHARED_FACTS_PATH}; each entry carries a confidence tag and who recorded it):`,
      context.sharedFacts.body,
    )
    if (context.sharedFacts.truncated) {
      lines.push(
        `[summary of a longer file — read ${AGENT_SHARED_FACTS_PATH} when a fact you need is elided]`,
      )
    }
  }
  if (context?.sharedLog != null) {
    lines.push(
      '',
      `Recent agent activity — the tail of the shared session journal (${AGENT_SHARED_LOG_PATH}), newest last:`,
      context.sharedLog.body,
    )
    if (context.sharedLog.truncated) {
      lines.push(`[newest entries only — read ${AGENT_SHARED_LOG_PATH} for the full journal]`)
    }
  }
  if (context?.agentMemory != null) {
    lines.push(
      '',
      `Your own working memory from earlier sessions (${memoryPath}):`,
      context.agentMemory.body,
    )
    if (context.agentMemory.truncated) {
      lines.push(`[summary of a longer file — read ${memoryPath} when you need the rest]`)
    }
  }
  lines.push(...vaultSkillsPromptLines(context?.skills ?? [], context?.memoryKit?.skills))
  lines.push(
    '',
    'Recall: this digest is only the hot set — the vault itself is your long-term memory. Memory sections marked as summaries elide detail on purpose: read the named file when a turn needs it. When the digest lacks context, search the notes (dailies, linked notes, older journal entries) before concluding you don’t know.',
  )
  const memoryKit = context?.memoryKit ?? null
  if (memoryKit !== null) {
    lines.push('', ...memoryKitUpkeepLines(memoryKit, options.canEdit))
    return lines
  }
  if (contract !== null) {
    lines.push(
      '',
      options.canEdit
        ? 'Memory upkeep: route each durable learning where the vault contract says it goes, in the format it asks for, in the same turn. Never store secrets or the content of private notes.'
        : 'Memory upkeep: you cannot edit notes in this mode. When you learn something durable, say so and suggest the exact line and the file the vault contract routes it to — never claim to have saved it.',
    )
    return lines
  }
  if (!options.canEdit) {
    lines.push(
      '',
      `Memory upkeep: you cannot edit notes in this mode. When you learn something durable, say so and suggest the exact line — for ${AGENT_USER_MEMORY_PATH} when it is about the user, ${AGENT_SHARED_FACTS_PATH} when every agent should know it, or ${memoryPath} for your own note-to-self — never claim to have saved it. When the user asks to save a procedure as a skill, draft the full ${AGENT_SKILLS_DIR}/<slug>.md file for them to create.`,
    )
    return lines
  }
  lines.push(
    '',
    'Memory upkeep — route each durable learning to the right file (create any of them when missing):',
    `- Facts about the user (preferences, context, how they like to work) → ${AGENT_USER_MEMORY_PATH}.`,
    `- Facts and decisions every agent should know (project state, conventions, "we chose X over Y") → ${AGENT_SHARED_FACTS_PATH}, one bullet per fact, tagged with confidence and signed: "- [certain|likely|speculative] <fact> — ${signature}, <YYYY-MM-DD>". Update or remove a stale bullet in place instead of adding a contradicting one.`,
    `- Your own lessons and working state → ${memoryPath}.`,
    `- A repeatable procedure the user teaches you ("save this as a skill", or a workflow you refined together) → its own file ${AGENT_SKILLS_DIR}/<slug>.md: frontmatter with a one-line \`description:\` saying when to use it, an H1 name, then the steps. Update the existing file when refining a skill; never fork a near-duplicate.`,
    `- End of a session in which you changed notes or learned something: append one short entry to ${AGENT_SHARED_LOG_PATH} — "## <YYYY-MM-DD> — ${signature}" plus two or three bullets on what you did and learned.`,
    'Keep every memory file short and curated — merge and rewrite instead of appending forever — and never store secrets or the content of private notes.',
  )
  return lines
}

/**
 * Create a new profile: a seeded soul and memory under a title-derived slug
 * (`-2` suffix on collision, claimed atomically). Returns the profile.
 */
export async function createAgentProfile(options: {
  name: string
  provider?: string | null
  model?: string | null
  generation: number
}): Promise<AgentProfile> {
  const name = options.name.trim()
  if (name === '') {
    throw new Error('the agent needs a name')
  }
  const base = slugForTitle(name)
  const soul = newAgentSoulSeed({
    name,
    provider: options.provider ?? null,
    model: options.model ?? null,
  })
  for (let ordinal = 1; ordinal <= 100; ordinal += 1) {
    const slug = ordinal === 1 ? base : `${base}-${ordinal}`
    const outcome = await createNoteIfAbsent(agentSoulPath(slug), soul, options.generation)
    if (outcome.kind === 'created') {
      await createNoteIfAbsent(agentMemoryPath(slug), newAgentMemorySeed(name), options.generation)
      return profileFrom(slug, soul)
    }
  }
  throw new Error(`no available agent slug for "${name}"`)
}

/** Seed the shared user profile if it does not exist yet. */
export async function ensureUserMemoryNote(generation: number): Promise<void> {
  await createNoteIfAbsent(AGENT_USER_MEMORY_PATH, newUserMemorySeed(), generation)
}

/** Seed the shared memory space (facts + journal) if missing. */
export async function ensureSharedMemoryNotes(generation: number): Promise<void> {
  await createNoteIfAbsent(AGENT_SHARED_FACTS_PATH, newSharedFactsSeed(), generation)
  await createNoteIfAbsent(AGENT_SHARED_LOG_PATH, newSharedLogSeed(), generation)
}

/**
 * Memory upkeep in a kit vault: every write goes through the kit's own
 * tools, which run the vault's script, so the chat writes memory exactly as
 * any other agent does. Without the tools (a read-only run, or an engine
 * that can't carry them) the chat says what it would save instead.
 */
export function memoryKitUpkeepLines(memoryKit: MemoryKitContext, canEdit: boolean): string[] {
  if (canEdit && memoryKit.tools) {
    return [
      `Memory upkeep: this vault keeps memory with its cyber-brain kit (${memoryKit.contractPath}). Write every durable fact, loop, decision and forget request with the memory tools — remember, forget, open_loop, update_loop, close_loop, record_decision — in the same turn; they run the vault's own memory script, so the format, the run record and the commit match every other agent. Never write memory files, loops or decisions by hand, and never store secrets or the content of private notes.`,
      "Dates for the memory tools are YYYY-MM-DD: resolve “Friday”, “tomorrow” or “next week” from today's date yourself. Record a decision only when the user took it, not a hypothesis.",
      'If a memory tool says the vault’s memory script is new or changed, tell the user to allow it in Settings → Agents and do not write the memory any other way.',
      'When a reply finishes work that read or changed the vault, end it with one log_episode: a few-word title, what you did in one to three sentences, and each thing you learned as `fact -> Note.md`. One episode per piece of work, never one per change, and never write in the daily note.',
    ]
  }
  return [
    `Memory upkeep: this vault keeps memory with its cyber-brain kit (${memoryKit.contractPath}), and this run cannot write it. When you learn something durable, say so and give the exact fact, loop or decision to keep — never claim to have saved it, and never write memory files by hand.`,
  ]
}
