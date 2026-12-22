import { hex } from './hex'

/** SHA-256 of `value`. */
export async function digest(value: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)))
}

/** A random secret of `bytes` bytes, in hex. */
export function randomSecret(bytes: number): string {
  return hex(crypto.getRandomValues(new Uint8Array(bytes)))
}

/** What the database keeps in place of a secret: its SHA-256, in hex. */
export async function hashSecret(secret: string): Promise<string> {
  return hex(await digest(secret))
}
