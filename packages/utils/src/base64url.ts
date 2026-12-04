/** `bytes` as unpadded base64url (RFC 4648 §5), the form tokens and PKCE use. */
export function base64Url(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) {
    binary += String.fromCodePoint(byte)
  }
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/u, '')
}

/** `byteLength` random bytes as base64url: a key, a state, a PKCE verifier. */
export function randomBase64Url(byteLength = 32): string {
  return base64Url(crypto.getRandomValues(new Uint8Array(byteLength)))
}
