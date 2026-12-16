import type { KoreCloudAccess } from '@kore/core'

/**
 * Dev harness only (`?cloudDemo=<url>&cloudKey=<key>`): the plain-browser
 * app talks to a Kore Cloud Worker (`wrangler dev`) as the owner, so the
 * screens that read it (Versions, Recently deleted) can be seen and tried
 * without the native shell. Sync itself does not run here: the vault is the
 * dev bridge's. Same-origin URLs (`/__cloud`) let a test proxy the Worker.
 */
export function devCloudAccess(): KoreCloudAccess | null {
  const params = new URLSearchParams(window.location.search)
  const url = params.get('cloudDemo')
  if (url === null) {
    return null
  }
  return {
    url: new URL(url, window.location.origin).href,
    key: params.get('cloudKey') ?? '',
    vaultRoot: '/dev',
    role: 'owner',
    deviceId: null,
  }
}
