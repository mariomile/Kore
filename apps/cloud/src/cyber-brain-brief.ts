import {
  BRIEF_DEFAULT_TOKENS,
  BRIEF_EPISODES,
  buildBrief,
  factsInNote,
  type Brief,
  type BriefFact,
} from '@kore/core/cyber-brain/brief'
import { collapseOneLine } from '@kore/core/cyber-brain/format'
import type { Caller } from './caller'
import { agentSlug, clock, requirePaths, type Refuse } from './cyber-brain-tools'
import type { NoteStore } from './store'

/** Where `facts` never looks, like the kit (SPEC 7): archive, runs, transit and skills. */
function factsSkip(system: string): readonly string[] {
  return ['archive', 'runs', 'memory/inbox', 'skills'].map((folder) => `${system}/${folder}/`)
}

/**
 * Fact lines the brief looks at for its topic, newest `since` first (the
 * order it shows them in), so a broad topic costs the same small read as a
 * narrow one (`facts.ts`). The brief shows fewer within its token budget.
 */
const BRIEF_FACT_LINES = 30

/** Fact lines the `facts` tool returns at most, when an agent asks for them by name. */
const FACTS_TOOL_LINES = 100

/** Fact lines true on `at` (default today) that contain every word of `query`. */
export async function cyberBrainFacts(
  store: NoteStore,
  query: string,
  at: string | undefined,
  refuse: Refuse,
  limit: number = FACTS_TOOL_LINES,
): Promise<BriefFact[]> {
  const { system } = await requirePaths(store, refuse)
  if (at !== undefined && !/^\d{4}-\d{2}-\d{2}$/.test(at)) {
    refuse('`at` must be YYYY-MM-DD')
  }
  const date = at ?? clock().today
  const skip = factsSkip(system)
  const lines = await store.facts(query, limit)
  return lines
    .filter((fact) => !skip.some((prefix) => fact.path.startsWith(prefix)))
    .flatMap((fact) =>
      factsInNote(fact.path, fact.text, query, date).map((found) => ({
        ...found,
        line: fact.line,
      })),
    )
}

/** The start-of-session brief (SPEC 4.9) over the vault in Kore Cloud. */
export async function cyberBrainBrief(
  store: NoteStore,
  args: { readonly topic?: string; readonly budget?: number },
  caller: Caller,
  refuse: Refuse,
): Promise<Brief> {
  const paths = await requirePaths(store, refuse)
  const topic = collapseOneLine(args.topic ?? '')
  const read = async (relative: string): Promise<string | undefined> =>
    (await store.get(`${paths.system}/${relative}`))?.source
  const [now, user, loops, episodes, facts] = await Promise.all([
    read('identity/NOW.md'),
    read('identity/USER.md'),
    read('memory/loops.md'),
    store.inFolder(paths.episodes, BRIEF_EPISODES),
    topic === ''
      ? Promise.resolve([])
      : cyberBrainFacts(store, topic, undefined, refuse, BRIEF_FACT_LINES),
  ])
  return buildBrief({
    today: clock().today,
    agent: agentSlug(caller.agent),
    topic,
    budget: args.budget ?? BRIEF_DEFAULT_TOKENS,
    system: paths.system,
    episodesPath: paths.episodes,
    now,
    user,
    loops,
    episodes: episodes.map((note) => ({ path: note.path, text: note.source })),
    facts,
  })
}
