/**
 * The cyber-brain brief (SPEC 4.9), pure and safe for both `@kore/core` and the
 * Kore Cloud Worker. Mirrors `buildBrief` of `cyber-brain/scripts/core.mjs`:
 * `brief.test.ts` runs the kit's shared vectors, so the Worker gives an agent
 * the brief `brain.mjs brief` makes of the same notes.
 */
import { compareText } from '@kore/utils'
import { type BriefSection, estimateBriefTokens, fitSections } from './brief-layout'
import {
  BRIEF_EPISODES,
  BRIEF_NOTES,
  type BriefNote,
  decisionSection,
  earlierSessionsSection,
  factSections,
  identitySection,
  lastSessionSection,
  loopSection,
  notesSection,
} from './brief-sections'
import { factsOn } from './fact-lines'
import { clipText, collapseOneLine } from './format'
import { isPrivateText, type MemoryNote, parseEpisodeNote } from './memory-notes'
import { onTopic, topicWords } from './topic'

export { BRIEF_EPISODES, BRIEF_NOTES, type BriefNote }

export const BRIEF_DEFAULT_TOKENS = 2000

/** A topic or a name may be as long as a text: the title gives its start. */
const MAX_LABEL = 80

/** What the caller read of the memory. Notes that turn out private or not on the topic stay out. */
export interface BriefInput {
  readonly today: string
  readonly agent?: string | undefined
  readonly topic?: string | undefined
  readonly budget?: number | undefined
  readonly system?: string | undefined
  readonly episodesPath?: string | undefined
  /** `identity/NOW.md` source. */
  readonly now?: string | undefined
  /** `identity/USER.md` source. */
  readonly user?: string | undefined
  /** `memory/loops.md` source. */
  readonly loops?: string | undefined
  /** The newest episodes, and those that may be on the topic. */
  readonly episodes?: readonly MemoryNote[] | undefined
  /** Notes of `memory/decisions/` that may be on the topic. */
  readonly decisions?: readonly MemoryNote[] | undefined
  /**
   * Notes whose fact lines may be on the topic, whole or as those lines alone:
   * without its frontmatter nothing here can tell that a note is private.
   */
  readonly factNotes?: readonly MemoryNote[] | undefined
  /** There are more of these notes, further from the topic. */
  readonly hasMoreFacts?: boolean | undefined
  /** The notes of the vault on the topic, the best first; more than {@link BRIEF_NOTES} say that there are more. */
  readonly notes?: readonly BriefNote[] | undefined
}

export interface Brief {
  readonly text: string
  readonly tokens: number
  readonly budget: number
  readonly sections: readonly BriefSection[]
}

function label(text: string | undefined): string {
  return clipText(collapseOneLine(text ?? ''), MAX_LABEL)
}

function titleOf({ today, agent, topic }: BriefInput): string {
  const reader = label(agent)
  const subject = label(topic)
  return `# Brief ${today}${reader && ` for ${reader}`}${subject && `: ${subject}`}`
}

function readable(notes: readonly MemoryNote[] = []): MemoryNote[] {
  return notes.filter(({ text }) => !isPrivateText(text))
}

/**
 * The start-of-session pack for any agent: the last session on the topic and
 * what it left to do, NOW, USER, then the loops, decisions, notes and facts on
 * the topic, inside a token budget. The same notes give the same text.
 */
export function buildBrief(input: BriefInput): Brief {
  const { today } = input
  const asked = Math.floor(input.budget ?? 0)
  const budget = asked > 0 ? asked : BRIEF_DEFAULT_TOKENS
  const words = topicWords(collapseOneLine(input.topic ?? ''))
  const hasTopic = words.length > 0
  const system = collapseOneLine(input.system ?? 'System')
  const episodesPath = collapseOneLine(input.episodesPath ?? `${system}/memory/episodes`)
  const open = (text = ''): string => (isPrivateText(text) ? '' : text)

  const episodes = readable(input.episodes)
    .flatMap((note) => parseEpisodeNote(note) ?? [])
    .toSorted(
      (left, right) => compareText(right.ended, left.ended) || compareText(right.path, left.path),
    )
  const [newest] = episodes
  const [last, ...earlier] = hasTopic
    ? onTopic(episodes, ({ title, body }) => `${title} ${body}`, words)
    : episodes.map((item) => ({ item, isPartial: false }))
  const onSubject = [
    loopSection(open(input.loops), words, today, `${system}/memory/loops.md`),
    decisionSection(readable(input.decisions), words, `${system}/memory/decisions/`),
    notesSection(hasTopic ? (input.notes ?? []) : []),
    ...factSections(
      factsOn(readable(input.factNotes), words, today, system),
      input.hasMoreFacts === true,
    ),
  ]
  const isUnknown =
    hasTopic && last === undefined && onSubject.every(({ items }) => items.length === 0)
  const { text, sections } = fitSections(
    isUnknown
      ? `${titleOf(input)}\n\nNothing here holds these words: try fewer, in the language of the notes.`
      : titleOf(input),
    [
      ...(newest === undefined ? [] : [lastSessionSection(newest, last, `${episodesPath}/`)]),
      identitySection('Now', open(input.now), `${system}/identity/NOW.md`),
      identitySection('User', open(input.user), `${system}/identity/USER.md`),
      ...onSubject,
      earlierSessionsSection(
        earlier.filter(({ item }) => item !== newest),
        `${episodesPath}/`,
      ),
    ].filter(({ items, others = 0 }) => items.length + others > 0),
    budget,
  )
  return { text, tokens: estimateBriefTokens(text), budget, sections }
}
