import { z } from 'zod'
import { inputSchemaOf, type ToolInputSchema } from '../agent-tools/define-tool'

/**
 * The memory tools `kore mcp` serves for a vault with a cyber-brain kit. Each
 * is one command of the vault's own script, so a tool is its arguments and the
 * options they become: the CLI reads this list from its copy
 * (`apps/cli/src/mcp/memory-tools.gen.json`) and runs `kore brain`.
 */
export interface KitTool {
  readonly name: string
  readonly description: string
  readonly inputSchema: ToolInputSchema
  readonly writes: true
  /** The words of the kit's command (`loop open`). */
  readonly command: readonly string[]
  /** Each argument with the option it becomes, once per item for a list. */
  readonly options: readonly (readonly [argument: string, option: string])[]
}

const text = (description: string) => z.string().describe(description)
const optional = (description: string) => text(description).optional()
const list = (description: string) => z.array(z.string()).optional().describe(description)

function kitTool(
  name: string,
  command: string,
  description: string,
  input: z.ZodRawShape,
): KitTool {
  return {
    name,
    description,
    inputSchema: inputSchemaOf(z.strictObject(input)),
    writes: true,
    command: command.split(' '),
    options: Object.keys(input).map((argument) => [
      argument,
      argument === 'facts' ? 'fact' : argument.replaceAll('_', '-'),
    ]),
  }
}

export const KIT_TOOLS: readonly KitTool[] = [
  kitTool(
    'remember',
    'remember',
    "Keep one durable memory the way the vault's kit does: a fact line `- fact [source: …; since: …]` in the note it belongs to (or the agent inbox, when the vault queues writes), with a run record and a commit. Give `source` (where it came from: a meeting, a chat, a document) for anything but a lesson; give `replaces` with the old line when a fact changes.",
    {
      text: text("The memory, one line, in the vault's language"),
      kind: z
        .enum(['fact', 'block', 'observation', 'lesson'])
        .optional()
        .describe(
          'fact (default), block (identity: NOW, USER or SOUL), observation, or lesson (yours)',
        ),
      source: optional('Where it came from'),
      target: optional('The note it belongs in, or NOW/USER/SOUL for a block'),
      replaces: optional('The line this one replaces, kept as was:'),
      since: optional('YYYY-MM-DD the fact holds from (default today)'),
      now: z
        .boolean()
        .optional()
        .describe('The user asked to write it now, even when the vault queues writes'),
    },
  ),
  kitTool(
    'forget',
    'forget',
    "Forget a topic or fact with the vault's kit: records an exclusion in System/memory/exclusions.md so no agent or import re-adds it. Pass `target` to also archive matching lines from that specific non-private note into System/archive/ (unscoped vault-wide scans are disabled to protect private notes).",
    {
      text: text('Topic or phrase to forget and exclude'),
      target: optional(
        'Optional non-private note path whose matching lines should also be archived; omit to only record the exclusion',
      ),
      reason: optional('Optional short reason for forgetting'),
      no_exclude: z
        .boolean()
        .optional()
        .describe(
          'Only valid with `target`: archive matching lines without adding an exclusion entry',
        ),
    },
  ),
  kitTool(
    'open_loop',
    'loop open',
    "Open a loop (something someone owes or must come back to) with the vault's kit: it gets an id, lands in the loop list and today's daily note, with a run record and a commit. Dates are YYYY-MM-DD.",
    {
      title: text('What has to happen, one line'),
      owner: optional('Who owes it (default the user)'),
      due: optional('YYYY-MM-DD it is due'),
      resurface: optional('YYYY-MM-DD to bring it back up'),
      state: optional('Where it stands now'),
      context: optional('The note or meeting it comes from'),
      status: z.enum(['open', 'waiting-user']).optional(),
    },
  ),
  kitTool(
    'update_loop',
    'loop update',
    'Update an open loop by its id: where it stands, its status, when to resurface it, or who owns it.',
    {
      id: text("The loop's id"),
      state: optional('Where it stands now'),
      status: z.enum(['open', 'waiting-user', 'closed']).optional(),
      resurface: optional('YYYY-MM-DD to bring it back up'),
      owner: optional('Who owes it now'),
    },
  ),
  kitTool('close_loop', 'loop close', 'Close a loop by its id with how it ended.', {
    id: text("The loop's id"),
    outcome: text('How it ended, one line'),
  }),
  kitTool(
    'record_decision',
    'decision new',
    "Record a decision the user made as its own decision note, the vault's kit format, with a run record and a commit. Only for a decision the user actually took, not a hypothesis.",
    {
      title: text('Short title'),
      description: optional('One line: what was decided about (defaults to the decision itself)'),
      decision: text('What was decided'),
      context: optional('Why it came up'),
      options: optional('The options considered'),
      tradeoffs: optional('What it costs, what it buys'),
    },
  ),
  kitTool(
    'log_episode',
    'episode',
    "End a working session with one episode, the vault's kit format: a note saying what you did and what you learned, linked to the notes it touched, with each learned fact written to the note it belongs in (as `remember` would), and `next`: what is left to do, which the next agent sees first. One per session, as the last step, not one per change. Never put transcripts or secrets in it.",
    {
      title: text('What the session was about, a few words'),
      summary: text('What you did and agreed, one to three sentences'),
      facts: list(
        "What you learned, one fact each as `fact -> Note.md` (the note it belongs in), or `fact -> ?` when you don't know the note",
      ),
      next: list('What is left to do, one item each, worded so another agent can pick the work up'),
      touched: list('Notes you read or changed (paths)'),
      started: optional(
        'When the session started, ISO time (default: since your last episode today)',
      ),
    },
  ),
]
