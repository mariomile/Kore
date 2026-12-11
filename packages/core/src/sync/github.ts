/**
 * GitHub specifics for backup/sync (Plan 12): device-flow auth, token
 * refresh, and the small REST surface (create/inspect the backup repo).
 *
 * Everything GitHub lives behind this public barrel by design — the Rust git
 * layer and sync engine are remote-agnostic, so supporting another host later
 * is a UX decision, not an engineering project.
 */
export { apiHeaders, readJson } from './github-api'
export {
  githubAppInstallUrl,
  isDeviceFlowConfigured,
  saveGithubAuth,
  loadGithubAuth,
  clearGithubAuth,
  deviceFlowStart,
  deviceFlowPoll,
  runDeviceFlow,
  getGithubToken,
  getAuthenticatedUser,
  type DeviceFlowStart,
  type DevicePollResult,
  type GithubAuth,
  type GithubUser,
} from './github-auth'
export {
  createGithubRepo,
  getGithubRepo,
  githubRemoteUrl,
  newRepoUrl,
  newSyncTokenUrl,
  FINE_GRAINED_TOKENS_URL,
  SYNC_TOKEN_EXPIRY_DAYS,
  parseGithubRemote,
  type GithubRepo,
  type GithubRepoRef,
} from './github-repos'
