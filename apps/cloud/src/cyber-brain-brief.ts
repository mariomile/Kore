import { BRIEF_EPISODES, buildBrief, type Brief } from '@kore/core/cyber-brain/brief'
import { factsOn, type TopicFact } from '@kore/core/cyber-brain/fact-lines'
import { collapseOneLine } from '@kore/core/cyber-brain/format'
import { topicWords } from '@kore/core/cyber-brain/topic'
import { isIsoDate } from '@kore/utils'
import type { Caller } from './caller'
import { agentSlug, clock, requirePaths } from './cyber-brain-vault'
import type { NoteStore } from './store'
import { ToolError } from './tool-error'

/** The facts on a topic, the most useful first. */
export interface FoundFacts {
  readonly facts: readonly TopicFact[]
  /** They come from the closest notes: others, further from the topic, were not read. */
  readonly isPart: boolean
}

/** The facts on `query` true on `at` (default today). */
export async function cyberBrainFacts(
  store: NoteStore,
  query: string,
  at: string | undefined,
): Promise<FoundFacts> {
  if (at !== undefined && !isIsoDate(at)) {
    throw new ToolError('`at` must be YYYY-MM-DD')
  }
  const { system } = await requirePaths(store)
  const words = topicWords(query)
  const { notes, hasMore } = await store.topics.facts(words, system)
  return { facts: factsOn(notes, words, at ?? clock().today, system), isPart: hasMore }
}

/** The start-of-session brief (SPEC 4.9) over the vault in Kore Cloud. */
export async function cyberBrainBrief(
  store: NoteStore,
  args: { readonly topic?: string | undefined; readonly budget?: number | undefined },
  caller: Caller,
): Promise<Brief> {
  const paths = await requirePaths(store)
  const topic = collapseOneLine(args.topic ?? '')
  const words = topicWords(topic)
  const read = async (relative: string): Promise<string | undefined> =>
    (await store.get(`${paths.system}/${relative}`))?.source
  const [now, user, loops, newest, related] = await Promise.all([
    read('identity/NOW.md'),
    read('identity/USER.md'),
    read('memory/loops.md'),
    store.inFolder(paths.episodes, BRIEF_EPISODES),
    store.topics.related(words, paths.system, paths.episodes),
  ])
  const older = related.episodes.filter(({ path }) => newest.every((note) => note.path !== path))
  return buildBrief({
    notes: related.notes,
    factNotes: related.facts.notes,
    hasMoreFacts: related.facts.hasMore,
    decisions: related.decisions,
    episodes: [...newest.map(({ path, source }) => ({ path, text: source })), ...older],
    today: clock().today,
    agent: agentSlug(caller.agent),
    topic,
    budget: args.budget,
    system: paths.system,
    episodesPath: paths.episodes,
    now,
    user,
    loops,
  })
}
