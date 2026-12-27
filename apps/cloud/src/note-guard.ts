import { MAX_SOURCE_BYTES, byteLength, isPrivateSource } from './note'
import { ToolError } from './tool-error'

/** Refuse text Kore Cloud must not hold: a private note, or one past its size limit. */
export function guardSource(source: string): void {
  if (isPrivateSource(source)) {
    throw new ToolError(
      'Kore Cloud never holds private notes. Mark a note private in the Kore app instead.',
      'PERMISSION',
    )
  }
  if (byteLength(source) > MAX_SOURCE_BYTES) {
    throw new ToolError('The note would be larger than Kore Cloud stores (1 MB).', 'LIMIT')
  }
}
