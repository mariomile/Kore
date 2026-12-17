import { readAsset, writeAsset } from '../graph/commands'
import { base64ToBytes, bytesToBase64 } from '../lib/base64'

/** The UTF-8 text of a `.canvas` file, pinned to the graph `generation`. */
export async function readCanvasFile(path: string, generation: number): Promise<string> {
  return new TextDecoder().decode(base64ToBytes(await readAsset(path, generation)))
}

/** Atomically replace a `.canvas` file with `source` (UTF-8 JSON). */
export async function writeCanvasFile(
  path: string,
  source: string,
  generation: number,
): Promise<void> {
  await writeAsset(path, bytesToBase64(new TextEncoder().encode(source)), generation)
}
