import { z } from 'zod'
import { CYBER_BRAIN_TRANSIT_KINDS } from '@kore/core/cyber-brain/format'
import { openTasksOf } from '@kore/core/tasks/task-vault'
import { cyberBrainBrief, cyberBrainFacts } from './cyber-brain-brief'
import { writeCyberBrainEpisode } from './cyber-brain-episode'
import { queueCyberBrainMemory } from './cyber-brain-vault'
import { type Tool, cappedArg, cloudTool, filled, listArg, optional, whyArg } from './tool'

/** How many of the caller's own tasks `brief` carries; list_tasks has the rest. */
const BRIEF_TASKS = 10

/** Facts `facts` returns, and the most it does. */
const FACTS = 20
const MAX_FACTS = 100

/** The tools of a vault with a memory (cyber-brain). */
export const CYBER_BRAIN_TOOLS: readonly Tool[] = [
  cloudTool({
    name: 'brief',
    description:
      "Call at the start of every session, after vault_guide: the last session on the topic and its next steps, the user's priorities and profile, then the loops, decisions, notes and facts on it. If someone else left next steps, offer to continue. `yourTasks`: open tasks given to you.",
    input: {
      topic: optional(z.string().describe("The task in a few words, in the notes' language")),
      budget: optional(z.int().min(200).max(8000).describe('Tokens (default 2000)')),
      agent: optional(z.string().describe('Your name, if several agents share this connection')),
    },
    writes: false,
    run: async (store, { agent, ...asked }, caller) => {
      const brief = await cyberBrainBrief(store, asked, caller)
      const name = agent ?? caller.agent
      const tasks = name === null ? [] : openTasksOf(await store.withOpenTasks(), name)
      return {
        brief: brief.text,
        tokens: brief.tokens,
        ...(tasks.length === 0 ? {} : { yourTasks: tasks.slice(0, BRIEF_TASKS) }),
      }
    },
  }),
  cloudTool({
    name: 'facts',
    description:
      'Facts true today, or on `at`, about a person, company, project or topic, with note, source and date. `event`: happened on a day, listed last. `was`: what it replaced. `oneOf` N: the note gives N different values, check which holds. `partial`: only some of the words match.',
    input: {
      query: filled.describe('A few words'),
      limit: cappedArg(FACTS, MAX_FACTS),
      at: optional(z.string().describe('YYYY-MM-DD: what was true then')),
    },
    writes: false,
    run: async (store, { query, limit, at }) => {
      const { facts, isPart } = await cyberBrainFacts(store, query, at)
      return {
        facts: facts.slice(0, limit),
        ...(facts.length > limit ? { leftOut: facts.length - limit } : {}),
        ...(isPart
          ? { note: 'Only the closest notes were read: more words find the others.' }
          : {}),
      }
    },
  }),
  cloudTool({
    name: 'log_episode',
    description:
      'Call on your own once, at the end of a session that changed or taught something. Writes one note of it: what you did, each fact worth keeping, and in `next` what is left to do, worded so another agent can go on. Never paste the transcript.',
    input: {
      title: filled.describe('What the session did, in a few words'),
      summary: filled.describe('Two or three sentences: what happened, what was agreed'),
      facts: listArg(
        'Each as "<fact> -> <Folder/Note.md>", or "-> ?" when you do not know the note',
      ),
      next: listArg('One item each'),
      touched: listArg('Other notes this session touched; your own writes are added'),
      started: optional(z.string().describe('ISO date-time the session started (default now)')),
      why: whyArg,
    },
    writes: true,
    run: async (store, args, caller) => await writeCyberBrainEpisode(store, args, caller),
  }),
  cloudTool({
    name: 'remember',
    description:
      'Call on your own whenever something worth keeping comes up: a fact about a person, project or company, a preference, a decision, a commitment. When it changes a fact you know, pass `replaces`. It is queued, and placed in its note overnight. Never store secrets.',
    input: {
      text: filled.describe("The memory, one line, in the vault's language"),
      kind: optional(z.enum(CYBER_BRAIN_TRANSIT_KINDS).describe('Default fact')),
      source: filled.describe('Where it came from: chat, meeting, tool, URL'),
      target: optional(
        z.string().describe('The note it belongs in, such as Projects/Atlas.md or NOW'),
      ),
      replaces: optional(z.string().describe('Words of the older fact it replaces')),
      since: optional(z.string().describe('YYYY-MM-DD it was first confirmed (default today)')),
      why: whyArg,
    },
    writes: true,
    run: async (store, args, caller) => await queueCyberBrainMemory(store, args, caller),
  }),
]
