import { CYBER_BRAIN_TRANSIT_KINDS } from '@kore/core/cyber-brain/format'
import { openTasksOf } from '@kore/core/tasks/task-vault'
import { cyberBrainBrief, cyberBrainFacts } from './cyber-brain-brief'
import { writeCyberBrainEpisode } from './cyber-brain-episode'
import { queueCyberBrainMemory } from './cyber-brain-vault'
import { type Args, type Tool, WRITES, READS, requiredArg, stringArg, stringsArg } from './tool'
import { ToolError } from './tool-error'

/** How many of the caller's own tasks `brief` carries; list_tasks has the rest. */
const BRIEF_TASKS = 10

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
      "Call first in every session, before any other memory tool. Returns about 2000 tokens of Markdown: the last working session by any agent (Claude Code, ChatGPT, Grok…) with what it left to do, the user's current priorities, open loops, the facts true today on your topic, earlier sessions and who the user is. Pass the topic of the task in a few words. If someone else left next steps, offer to continue from them. `yourTasks` lists the open tasks the user or another agent gave you.",
    inputSchema: {
      type: 'object',
      properties: {
        topic: { type: 'string', description: 'What the task is about, in a few words' },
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
        sections: brief.sections,
        ...(tasks.length === 0 ? {} : { yourTasks: tasks.slice(0, BRIEF_TASKS) }),
      }
    },
  },
  {
    name: 'facts',
    description:
      "The memory's fact lines (`- fact [source: …; since: …]`) true today, or on `at`, that contain every word of the query: what is known now about a person, company, project or topic, with where it came from and since when.",
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string' },
        at: { type: 'string', description: 'YYYY-MM-DD: what was true on that date instead' },
      },
      required: ['query'],
    },
    annotations: READS,
    run: async (store, args) => {
      return {
        facts: await cyberBrainFacts(store, requiredArg(args, 'query'), stringArg(args, 'at')),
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
