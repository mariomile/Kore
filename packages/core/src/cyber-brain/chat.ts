import type { AgentPromptContext } from '../ai/agent-profiles'
import { loadCyberBrainConfig } from './config'
import { runBrainCommand, type BrainCommand, type BrainResult } from './script'
import { MEMORY_CHAT_AGENT } from './trust'

/**
 * The API-key chat's memory writer (Plan 35): each memory tool call runs the
 * vault's own kit script through the gated `kit_script_run`, signed as the
 * Kore chat and pinned to the turn's vault generation. Null when the vault
 * has no kit (or no vault is open), so the engine leaves the tools out.
 */
export async function memoryWriteForChat(
  context: AgentPromptContext | null,
  generation: number | null,
): Promise<((command: BrainCommand) => Promise<BrainResult>) | null> {
  if (context?.memoryKit == null || generation === null) return null
  const config = await loadCyberBrainConfig().catch(() => null)
  if (config === null) return null
  return async (command) =>
    await runBrainCommand(config, command, { agent: MEMORY_CHAT_AGENT }, generation)
}
