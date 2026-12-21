/** Lowercase hex of `bytes`: SHA-256 digests and random secrets. */
export function hex(bytes: Uint8Array): string {
  return [...bytes].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}
