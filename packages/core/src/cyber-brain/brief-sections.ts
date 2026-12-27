/**
 * What each section of a brief says (SPEC 4.9). Mirrors
 * `cyber-brain/scripts/core.mjs`; the vectors of `brief-vectors.json` hold both.
 */
import { compareText } from '@kore/utils'
import type { DraftSection } from './brief-layout'
import type { TopicFact } from './fact-lines'
import { clipText, collapseOneLine } from './format'
import { isOpenLoop, parseMemoryLoops, type MemoryLoop } from './loops'
import {
  type DecisionNote,
  type EpisodeNote,
  identityLines,
  type MemoryNote,
  noteName,
  parseDecisionNote,
} from './memory-notes'
import { foldWords, onTopic, type OnTopic, type TopicWord } from './topic'

/** The part of the budget each section is sure of. */
const SHARES = {
  session: 0.2,
  now: 0.2,
  user: 0.2,
  loops: 0.1,
  decisions: 0.07,
  notes: 0.05,
  facts: 0.13,
  events: 0.03,
  earlier: 0.02,
}

const MAX_SUMMARY = 600
const MAX_NEXT = 240
const MAX_STATE = 200
const MAX_FACT = 240
const MAX_SOURCE = 60
const MAX_LOOPS = 10
const MAX_DECISIONS = 5
const MAX_FACTS = 30
const MAX_EVENTS = 8
const MAX_EARLIER = 5

/**
 * How many of the newest episodes a brief reads, and of those on its topic: one
 * more than it shows says that there are more.
 */
export const BRIEF_EPISODES = MAX_EARLIER + 2

/** How many notes on the topic a brief names. */
export const BRIEF_NOTES = 5

/** Said of what holds some words of the topic, not all. */
const PARTIAL = 'some words only'

/** A note that bears on the topic. */
export interface BriefNote {
  readonly path: string
  /** The day it last changed. */
  readonly changed: string
  /** It holds some words of the topic, not all. */
  readonly partial?: boolean | undefined
}

function tagged(text: string, tags: readonly (string | false)[]): string {
  const said = tags.filter((tag) => tag !== false && tag !== '')
  return said.length === 0 ? text : `${text} (${said.join(', ')})`
}

/** The first `max` of `items` as lines, and how many others there are. */
function capped<Item>(
  items: readonly Item[],
  max: number,
  lineOf: (item: Item) => string,
): Pick<DraftSection, 'items' | 'others'> {
  return { items: items.slice(0, max).map(lineOf), others: Math.max(0, items.length - max) }
}

/** How a section tells of the items it leaves out, and where they are. */
function countLeft(where: string): DraftSection['more'] {
  return (left) => `- (${left} more: ${where})`
}

/** The same of items the caller stops looking for soon after those shown: how many there are nobody knows. */
function sayMore(where: string): DraftSection['more'] {
  return () => `- (more: ${where})`
}

function sessionItems({ item: episode, isPartial }: OnTopic<EpisodeNote>): string[] {
  const { title, agent, ended, path, summary, next } = episode
  const when = ended.replace('T', ' ').replace(/:\d{2}Z$/, 'Z')
  return [
    `**${title}**: ${agent}, ${when} ([[${noteName(path)}]]${isPartial ? `, ${PARTIAL}` : ''})`,
    ...(summary === '' ? [] : [clipText(summary, MAX_SUMMARY)]),
    ...next.map((step) => `- next: ${clipText(step, MAX_NEXT)}`),
  ]
}

function sessionLine({ item, isPartial }: OnTopic<EpisodeNote>): string {
  const { date, agent, title, path, next } = item
  return tagged(`- ${date} ${agent}: ${title}`, [
    `[[${noteName(path)}]]`,
    next.length > 0 && `${next.length} next`,
    isPartial && PARTIAL,
  ])
}

/** The last session on the topic in full, and the last of all in a line when that is another. */
export function lastSessionSection(
  newest: EpisodeNote,
  last: OnTopic<EpisodeNote> | undefined,
  where: string,
): DraftSection {
  const isNewest = last?.item === newest
  const newestLine = sessionLine({ item: newest, isPartial: false })
  return {
    name: last === undefined || isNewest ? 'Last session' : 'Last session on the topic',
    share: SHARES.session,
    items: [
      ...(last === undefined ? [] : sessionItems(last)),
      ...(isNewest ? [] : [`${newestLine}, the newest, on something else`]),
    ],
    more: countLeft(where),
  }
}

export function earlierSessionsSection(
  episodes: readonly OnTopic<EpisodeNote>[],
  where: string,
): DraftSection {
  return {
    name: 'Earlier sessions',
    share: SHARES.earlier,
    ...capped(episodes, MAX_EARLIER, sessionLine),
    more: sayMore(where),
  }
}

/** Who the user is, or what counts now: the text of an identity note, one item per line. */
export function identitySection(name: 'Now' | 'User', source: string, where: string): DraftSection {
  return {
    name,
    share: name === 'Now' ? SHARES.now : SHARES.user,
    items: identityLines(source),
    more: countLeft(where),
  }
}

function dueText(resurface: string, today: string): string {
  if (resurface === today) {
    return 'due today'
  }
  return resurface < today ? `past ${resurface}, check if still open` : `resurface ${resurface}`
}

function loopLine(loop: MemoryLoop, twin: MemoryLoop | null, today: string): string {
  const { id, title, status, state, opened, resurface, owner } = loop
  return tagged(`- ${id}: ${title}${state ? `: ${clipText(state, MAX_STATE)}` : ''}`, [
    status === 'waiting-user' && 'waiting for the user',
    owner ? `owner ${owner}` : false,
    opened ? `opened ${opened}` : false,
    resurface ? dueText(resurface, today) : false,
    twin !== null && `same title as ${twin.id}`,
  ])
}

/** The open loops on the topic, or without one those due first; the rest as a count. */
export function loopSection(
  source: string,
  words: readonly TopicWord[],
  today: string,
  where: string,
): DraftSection {
  const loops = parseMemoryLoops(source)
    .filter(isOpenLoop)
    .toSorted(
      (left, right) =>
        compareText(left.resurface || '9999', right.resurface || '9999') ||
        compareText(left.id, right.id),
    )
  const textOf = ({ id, title, state }: MemoryLoop): string =>
    `${id.slice('loop-'.length)} ${title === id ? '' : title} ${state ?? ''}`
  // One with only some of the words is most often about something else: it is counted.
  const related =
    words.length === 0
      ? loops
      : onTopic(loops, textOf, words).flatMap(({ item, isPartial }) => (isPartial ? [] : [item]))
  const { items } = capped(related, MAX_LOOPS, (loop) => {
    const first = related.find(({ title }) => foldWords(title) === foldWords(loop.title))
    return loopLine(loop, first === undefined || first === loop ? null : first, today)
  })
  const past = loops.filter(({ resurface }) => resurface && resurface < today).length
  const overdue = past > 0 ? `; ${past} of all ${loops.length} past their date` : ''
  return {
    name: 'Open loops',
    share: SHARES.loops,
    items,
    others: loops.length - items.length,
    more: (left) => `- (${left} more open${overdue}: ${where})`,
  }
}

/** `superseded` for one that names what replaced it, whatever its status says. */
function stateOf({ status, supersededBy }: DecisionNote): string {
  return supersededBy === '' ? status.toLowerCase() : 'superseded'
}

/** The states of a decision that is not in force, in the order they are shown after it. */
const NOT_IN_FORCE = ['proposed', 'superseded']

function decisionLine({ item, isPartial }: OnTopic<DecisionNote>): string {
  const { path, date, title, supersededBy } = item
  const state = stateOf(item) || 'no status'
  return tagged(`- ${date === '' ? '' : `${date} `}${title}`, [
    supersededBy === '' ? state : `${state} by ${supersededBy}`,
    `[[${noteName(path)}]]`,
    isPartial && PARTIAL,
  ])
}

/** The decisions on the topic: those in force, then the proposed, then the superseded, the newest first. */
export function decisionSection(
  notes: readonly MemoryNote[],
  words: readonly TopicWord[],
  where: string,
): DraftSection {
  const rank = (decision: DecisionNote): number => NOT_IN_FORCE.indexOf(stateOf(decision))
  const decisions = notes
    .map(parseDecisionNote)
    .toSorted(
      (left, right) =>
        rank(left) - rank(right) ||
        compareText(right.date, left.date) ||
        compareText(left.path, right.path),
    )
  const textOf = ({ path, title, description }: DecisionNote): string =>
    `${noteName(path)} ${title} ${description}`
  return {
    name: 'Decisions',
    share: SHARES.decisions,
    ...capped(onTopic(decisions, textOf, words), MAX_DECISIONS, decisionLine),
    more: sayMore(where),
  }
}

export function notesSection(notes: readonly BriefNote[]): DraftSection {
  return {
    name: 'Notes',
    share: SHARES.notes,
    ...capped(notes, BRIEF_NOTES, ({ path, changed, partial }) =>
      tagged(`- ${path}`, [`changed ${changed}`, partial === true && PARTIAL]),
    ),
    more: sayMore('search the vault'),
  }
}

function factLine(found: TopicFact): string {
  const { path, fact, source, since, was, confidence, oneOf, partial } = found
  return tagged(`- ${clipText(collapseOneLine(fact), MAX_FACT)}`, [
    path.replace(/\.md$/, ''),
    since !== undefined && `since ${since}`,
    `from ${clipText(source, MAX_SOURCE)}`,
    was !== undefined && `before: ${clipText(was, MAX_SOURCE)}`,
    confidence !== undefined && `${confidence} confidence`,
    oneOf !== undefined && `one of ${oneOf} values there`,
    partial === true && PARTIAL,
  ])
}

/** How things are, and apart from it what happened on a day; nobody counted them all when `hasMore`. */
export function factSections(facts: readonly TopicFact[], hasMore: boolean): DraftSection[] {
  const more = hasMore ? sayMore('ask facts') : countLeft('ask facts')
  const lasting = facts.filter(({ event }) => event !== true)
  const events = facts.filter(({ event }) => event === true)
  return [
    { name: 'Facts', share: SHARES.facts, ...capped(lasting, MAX_FACTS, factLine), more },
    { name: 'Dated events', share: SHARES.events, ...capped(events, MAX_EVENTS, factLine), more },
  ]
}
