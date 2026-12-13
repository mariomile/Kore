/**
 * Kore Cloud (Plan 34): the vault always on for every agent, in the user's
 * own Cloudflare account. Everything here is host-neutral (transport and
 * notes come in as arguments), so `kore cloud setup` under Node and the app's
 * Settings run the same code. The app's own bindings (keychain, the open
 * vault) are in `./app`.
 */
export * from './activate'
export * from './client'
export * from './note-versions'
export * from './cloudflare'
export * from './file-sync-engine'
export { FILES_FREE_LIMIT_BYTES, MAX_FILE_BYTES } from './file-rules'
export * from './pairing'
export * from './provision'
export * from './sync-engine'
export * from './sync-overview'
export * from './sync-state'
export * from './upload'
export * from './worker-version'
export {
  MAX_SOURCE_BYTES,
  byteLength,
  describeNote,
  isNotePath,
  isPrivateSource,
} from './note-rules'
