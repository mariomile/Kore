/**
 * `@kore/core` sync domain (Plan 12) — GitHub backup & sync over the Rust
 * git primitives: typed command bindings, the GitHub module (device flow,
 * token refresh, repo API), and the debounced sync engine.
 */
export {
  gitStatus,
  gitSetup,
  gitDisconnect,
  gitClone,
  gitCommitAll,
  gitFetch,
  gitMergeRemote,
  gitPush,
  gitAgentSnapshot,
  gitChangedSince,
  gitNoteHistory,
  gitNoteVersion,
  type GitStatus,
  type NoteVersion,
  type CommitOutcome,
  type MergeOutcome,
  type PushOutcome,
  type SkippedFile,
  type ChangedFile,
} from './commands'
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
  parseGithubRemote,
  githubRemoteUrl,
  newRepoUrl,
  newSyncTokenUrl,
  FINE_GRAINED_TOKENS_URL,
  SYNC_TOKEN_EXPIRY_DAYS,
  createGithubRepo,
  getGithubRepo,
  getAuthenticatedUser,
  type GithubAuth,
  type DeviceFlowStart,
  type DevicePollResult,
  type GithubRepoRef,
  type GithubRepo,
  type GithubUser,
} from './github'
export {
  cloneGithubVault,
  PublicRepoRefusedError,
  type CloneGithubVaultOptions,
} from './github-clone'
export { createGist, updateGist, deleteGist, type PublishedGist, type GistFile } from './gists'
export {
  createSyncEngine,
  isDeletionPause,
  isSyncError,
  type SyncEngine,
  type SyncEngineOptions,
  type SyncErrorKind,
  type SyncStatus,
  type SyncProgress,
  type SyncStep,
} from './engine'
export { mergeNoteText, mergeNoteTextCleanly } from './note-merge'
export {
  SITTING_GAP_MS,
  activityAuthor,
  activityAuthorKey,
  gitActivity,
  groupSittings,
  type ActivityAuthor,
  type ActivityCommit,
  type ActivityFile,
  type ActivityPage,
  type ActivitySitting,
  type SittingNote,
} from './activity'
export {
  gitBlame,
  lineAuthorKey,
  lineAuthors,
  type LineAuthor,
  type NoteBlame,
} from './line-authors'
export {
  AGENT_INK_WINDOW_MS,
  agentInkFrom,
  agentInkSummary,
  awayRuns,
  agentTouches,
  type AgentTouch,
  loadRecentActivity,
  type AgentInk,
  type InkedSitting,
} from './agent-ink'
export {
  acceptProposal,
  describeProposal,
  listProposals,
  rejectProposal,
  type Proposal,
  type ProposalLine,
  type ProposalPreview,
} from './proposals'
export {
  gitUndoPreview,
  undoSitting,
  undoSittings,
  type UndoConflictReason,
  type UndoPreview,
  type UndoSittingOptions,
  type UndoSittingResult,
} from './undo'
