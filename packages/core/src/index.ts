/**
 * `@kore/core` — the TypeScript business-logic layer.
 *
 * Per the architecture conventions, all reads, orchestration, AI/provider
 * calls, and privacy guards live here; the Rust shell provides only native
 * primitives reached through the injected bridge.
 *
 * API stability: the typed command bindings, schemas, and error contract are
 * the surface apps build on. The smaller export barrels below preserve this
 * public surface while keeping each file reviewable.
 */
export * from './exports/platform'
export * from './exports/ai-actions'
export * from './exports/sync-markdown-indexing'
export * from './cyber-brain'
export * from './app/changelog'
export {
  activateKoreCloudForVault,
  forgetKoreCloud,
  isICloudRoot,
  koreCloudCanSyncPhoneVault,
  koreCloudClient,
  loadKoreCloud,
  loadKoreCloudAccess,
  loadKoreCloudAccessForVault,
  moveKoreCloudToVault,
  pairKoreCloud,
  refreshKoreCloudWorker,
  refreshKoreCloudPlan,
  sameVaultRoot,
  vaultRootKey,
  type KoreCloudAccess,
  type StoredKoreCloud,
  type WorkerRefresh,
} from './cloud/app'
export {
  startVaultCloudSync,
  type SettledCloudSync,
  type VaultCloudSync,
  type VaultCloudSyncOptions,
} from './cloud/vault-sync'
export {
  agentSetupMessage,
  claudeConnectorInstallUrl,
  remoteCodingAgentSetup,
  remoteMcpConfigJson,
} from './cloud/agent-setup'
export {
  connectorUrl as koreCloudConnectorUrl,
  tokenPageUrl as koreCloudTokenPageUrl,
  KoreCloud,
  countLineChanges,
  noteVersionTimeline,
  restoreReason,
  restoredNotePath,
  RESTORE_NAME_ATTEMPTS,
  versionDiffMarkdown,
  versionWriter,
  versionWriterLabel,
  type CloudKeptVersion,
  type CloudNoteHistory,
  type NoteVersionEntry as CloudNoteVersion,
  type VersionChange,
  type VersionWriter,
  type VersionsSelf,
  type CloudFileState,
  type CloudPathState,
  type CloudSyncState,
  type CloudSyncStatus,
  type KoreCloudAgent,
  type KoreCloudDevice,
  type DeviceKind as KoreCloudDeviceKind,
  type KoreCloudDevices,
  type PairingInvite,
  pairingLink,
  parsePairingLink,
  choosePrimary,
  PHONE_VAULT_IN_ICLOUD,
  cloudOverviewStatus,
  gitOverviewStatus,
  overviewDevices,
  syncSummary,
  SYNC_METHOD_NAMES,
  type AgentApp,
  type ConnectLink,
  type PairingCode,
  type SyncBackups,
  type SyncControls,
  type SyncDevice,
  type SyncOverviewStatus,
  type SyncPrimary,
  type SyncStorage,
  type SyncedFile,
  type SyncStorageParts,
  type SyncFiles,
  type CloudPlan,
  type SyncedNote,
  type UploadReport as KoreCloudUploadReport,
} from './cloud'
