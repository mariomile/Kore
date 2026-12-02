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

/** Notes `facts` and the brief scan: the best full-text matches holding fact lines. */
const FACT_NOTES = 50

/** Fact lines true on `at` (default today) that contain every word of `query`. */
export async function cyberBrainFacts(
  store: NoteStore,
  query: string,
  at: string | undefined,
  refuse: Refuse,
): Promise<BriefFact[]> {
  const { system } = await requirePaths(store, refuse)
  if (at !== undefined && !/^\d{4}-\d{2}-\d{2}$/.test(at)) {
    refuse('`at` must be YYYY-MM-DD')
  }
  const date = at ?? clock().today
  const skip = factsSkip(system)
  const notes = await store.withFactLines(query, FACT_NOTES)
  return notes
    .filter((note) => !skip.some((prefix) => note.path.startsWith(prefix)))
    .flatMap((note) => factsInNote(note.path, note.source, query, date))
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
    topic === '' ? Promise.resolve([]) : cyberBrainFacts(store, topic, undefined, refuse),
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
