import { STATS_DAYS } from './call-stats'
import { type Tool, READS, positiveArg } from './tool'

const DEFAULT_DAYS = 7

/** How the tools are doing, for whoever looks into a slow or failing connection. */
export const STATS_TOOL: Tool = {
  name: 'tool_stats',
  description:
    'How these tools have been doing, when the user asks: calls, outcomes, milliseconds and tokens per tool.',
  inputSchema: {
    type: 'object',
    properties: {
      days: {
        type: 'integer',
        minimum: 1,
        maximum: STATS_DAYS,
        description: `Default ${DEFAULT_DAYS}`,
      },
    },
  },
  annotations: READS,
  run: async (store, args) => {
    const days = Math.min(positiveArg(args, 'days') ?? DEFAULT_DAYS, STATS_DAYS)
    return await store.callStats().report(days)
  },
}
