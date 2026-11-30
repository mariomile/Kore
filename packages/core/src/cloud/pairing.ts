/**
 * How a phone joins Kore Cloud (Plan 34, slice 4). The Mac asks its Worker
 * for a pairing code and shows it as a QR code holding a `kore://pair` link;
 * the phone's camera opens that link in Kore, which trades the code for the
 * phone's own device key. The code works once and for ten minutes, and the
 * owner key never leaves the Mac.
 */

/** The deep-link verb of a pairing link: `kore://pair?url=…&code=…`. */
export const PAIRING_VERB = 'pair'

export interface PairingInvite {
  /** The Worker's https URL. */
  url: string
  code: string
}

/** The link a pairing QR code holds. */
export function pairingLink(invite: PairingInvite): string {
  const query = new URLSearchParams({ url: invite.url, code: invite.code })
  return `kore://${PAIRING_VERB}?${query}`
}

export interface ParsePairingOptions {
  /**
   * Also accept a plain-http Worker on this machine (`localhost`,
   * `127.0.0.1`, `[::1]`): a development Worker under `wrangler dev`. Only
   * development builds pass it; a shipped app joins https Workers only.
   */
  allowLoopback?: boolean
}

const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]'])

/** The invite in a pairing link, or null for anything else. */
export function parsePairingLink(
  raw: string,
  { allowLoopback = false }: ParsePairingOptions = {},
): PairingInvite | null {
  let link: URL
  try {
    link = new URL(raw)
  } catch {
    return null
  }
  if (link.protocol !== 'kore:' || link.host.toLowerCase() !== PAIRING_VERB) {
    return null
  }
  const url = link.searchParams.get('url')
  const code = link.searchParams.get('code')
  if (url === null || code === null || !/^[0-9a-f]{16,128}$/.test(code)) {
    return null
  }
  try {
    const worker = new URL(url)
    const secure =
      worker.protocol === 'https:' ||
      (allowLoopback && worker.protocol === 'http:' && LOOPBACK_HOSTS.has(worker.hostname))
    return secure && worker.username === '' && worker.password === ''
      ? { url: worker.origin, code }
      : null
  } catch {
    return null
  }
}
