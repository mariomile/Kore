import { STATS_DAYS } from './call-stats'
import { cappedArg, cloudTool } from './tool'

const DEFAULT_DAYS = 7

/** How the tools are doing, for whoever looks into a slow or failing connection. */
export const STATS_TOOL = cloudTool({
  name: 'tool_stats',
  description:
    'How these tools have been doing, when the user asks: calls, outcomes, milliseconds and tokens per tool.',
  input: { days: cappedArg(DEFAULT_DAYS, STATS_DAYS) },
  writes: false,
  run: async (store, { days }) => await store.callStats().report(days),
})
