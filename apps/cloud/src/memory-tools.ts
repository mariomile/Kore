import { CYBER_BRAIN_TRANSIT_KINDS } from '@kore/core/cyber-brain/format'
import { openTasksOf } from '@kore/core/tasks/task-vault'
import { cyberBrainBrief, cyberBrainFacts } from './cyber-brain-brief'
import { writeCyberBrainEpisode } from './cyber-brain-episode'
import { queueCyberBrainMemory } from './cyber-brain-vault'
import {
  type Args,
  limitArg,
  limitSchema,
  READS,
  requiredArg,
  stringArg,
  stringsArg,
  type Tool,
  WRITES,
} from './tool'
import { ToolError } from './tool-error'

/** How many of the caller's own tasks `brief` carries; list_tasks has the rest. */
const BRIEF_TASKS = 10

/** Facts `facts` returns, and the most it does. */
const FACTS = 20
const MAX_FACTS = 100

function budget(args: Args): number | undefined {
  const value = args.budget
  if (value === undefined || value === null) {
    return undefined
  }
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 200 || value > 8000) {
    throw new ToolError('`budget` must be a whole number of tokens from 200 to 8000')
  }
  return value
}

/** The tools of a vault with a memory (cyber-brain). */
export const CYBER_BRAIN_TOOLS: readonly Tool[] = [
  {
    name: 'brief',
    description:
      "Call first in every session. About 2000 tokens of Markdown: the last session on the topic and its next steps, the user's priorities and profile, then the loops, decisions, notes and facts on it. If someone else left next steps, offer to continue. `yourTasks`: open tasks given to you.",
    inputSchema: {
      type: 'object',
      properties: {
        topic: { type: 'string', description: "The task in a few words, in the notes' language" },
        budget: {
          type: 'integer',
          minimum: 200,
          maximum: 8000,
          description: 'Token budget (default 2000)',
        },
        agent: {
          type: 'string',
          description:
            'Your own name, as the user calls you, when several agents share this connection',
        },
      },
    },
    annotations: READS,
    run: async (store, args, caller) => {
      const topic = stringArg(args, 'topic')
      const tokens = budget(args)
      const brief = await cyberBrainBrief(
        store,
        {
          ...(topic !== undefined ? { topic } : {}),
          ...(tokens !== undefined ? { budget: tokens } : {}),
        },
        caller,
      )
      const name = stringArg(args, 'agent') ?? caller.agent
      const tasks = name === null ? [] : openTasksOf(await store.withOpenTasks(), name)
      return {
        brief: brief.text,
        tokens: brief.tokens,
        ...(tasks.length === 0 ? {} : { yourTasks: tasks.slice(0, BRIEF_TASKS) }),
      }
    },
  },
  {
    name: 'facts',
    description:
      'Facts true today, or on `at`, about a person, company, project or topic, with note, source and date. `event`: happened on a day, listed last. `was`: what it replaced. `oneOf` N: the note gives N different values, check which holds. `partial`: only some of the words match.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', description: 'A few words' },
        limit: { ...limitSchema(FACTS), maximum: MAX_FACTS },
        at: { type: 'string', description: 'YYYY-MM-DD: what was true on that date instead' },
      },
      required: ['query'],
    },
    annotations: READS,
    run: async (store, args) => {
      const limit = limitArg(args, FACTS, MAX_FACTS)
      const { facts, isPart } = await cyberBrainFacts(
        store,
        requiredArg(args, 'query'),
        stringArg(args, 'at'),
      )
      return {
        facts: facts.slice(0, limit),
        ...(facts.length > limit ? { leftOut: facts.length - limit } : {}),
        ...(isPart
          ? { note: 'Only the closest notes were read: more words find the others.' }
          : {}),
      }
    },
  },
  {
    name: 'log_episode',
    description:
      'Call on your own, without being asked, once at the end of a working session that changed something or taught you something. It claims the note writes you made this session. Writes one episode note: what you did (title, two or three sentences), each fact worth keeping as "<fact> -> <Folder/Note.md>", and `next`: what is left to do, worded so another agent (on any app) can pick the work up from its brief. Never paste the transcript.',
    inputSchema: {
      type: 'object',
      properties: {
        title: { type: 'string', description: 'What the session did, in a few words' },
        summary: {
          type: 'string',
          description: 'Two or three sentences: what happened, what was agreed',
        },
        facts: {
          type: 'array',
          items: { type: 'string' },
          description: '"<fact> -> <Folder/Note.md>" each; "-> ?" when you do not know the note',
        },
        next: {
          type: 'array',
          items: { type: 'string' },
          description: 'What is left to do, one item each',
        },
        touched: {
          type: 'array',
          items: { type: 'string' },
          description: 'Notes you edited this session',
        },
        started: { type: 'string', description: 'ISO date-time the session started (default now)' },
      },
      required: ['title', 'summary'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const started = stringArg(args, 'started')
      return await writeCyberBrainEpisode(
        store,
        {
          title: requiredArg(args, 'title'),
          summary: requiredArg(args, 'summary'),
          facts: stringsArg(args, 'facts'),
          next: stringsArg(args, 'next'),
          touched: stringsArg(args, 'touched'),
          ...(started !== undefined ? { started } : {}),
        },
        caller,
      )
    },
  },
  {
    name: 'remember',
    description:
      "Call on your own, without being asked, whenever something worth keeping comes up (a fact about a person, project or company, a preference, a decision, a commitment). Queue one durable memory in this vault's cyber-brain transit (`System/memory/inbox/<agent>/YYYY-MM-DD.md`) with a run record, so nightly `dream` places and deduplicates it. Pass `since` (YYYY-MM-DD) with the original confirmation date when migrating older memories; pass `replaces` when updating an existing fact. Never store secrets.",
    inputSchema: {
      type: 'object',
      properties: {
        text: { type: 'string', description: "The memory, one line, in the vault's language" },
        kind: {
          type: 'string',
          enum: [...CYBER_BRAIN_TRANSIT_KINDS],
          description: 'fact (default), observation, block, loop, decision, or skill',
        },
        source: { type: 'string', description: 'Where it came from (chat, meeting, tool, URL)' },
        target: {
          type: 'string',
          description: 'Optional note path it belongs in (e.g. Projects/Atlas.md or NOW)',
        },
        replaces: {
          type: 'string',
          description: 'Words of the older fact this replaces, if any',
        },
        since: {
          type: 'string',
          description: 'YYYY-MM-DD when the fact was originally confirmed (default today)',
        },
      },
      required: ['text', 'source'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const kind = stringArg(args, 'kind')
      const target = stringArg(args, 'target')
      const replaces = stringArg(args, 'replaces')
      const since = stringArg(args, 'since')
      return await queueCyberBrainMemory(
        store,
        {
          text: requiredArg(args, 'text'),
          source: requiredArg(args, 'source'),
          ...(kind !== undefined ? { kind } : {}),
          ...(target !== undefined ? { target } : {}),
          ...(replaces !== undefined ? { replaces } : {}),
          ...(since !== undefined ? { since } : {}),
        },
        caller,
      )
    },
  },
]
