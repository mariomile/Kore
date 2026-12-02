export {
  AI_PROVIDERS,
  aiProvider,
  aiModelLabel,
  aiProviderRequiresApiKey,
  DEFAULT_CONTEXT_WINDOW,
  modelContextWindow,
  type AiProviderInfo,
  type AiModelOption,
} from '../ai/provider-catalog'
export { aiKeySecretName, aiApiKeyForConfig } from '../ai/secrets'
export {
  credentialTransportRefusal,
  isPlainHttpPublicUrl,
  PLAIN_HTTP_KEY_REFUSAL,
} from '../ai/credential-transport'
export { redactSecrets } from '../ai/redact-secrets'
export {
  chatGptAccessToken,
  chatGptModels,
  chatGptSession,
  connectChatGpt,
  signInWithChatGpt,
  signOutOfChatGpt,
  type ChatGptSession,
  type ChatGptSignInBrowser,
} from '../ai/chatgpt-sign-in'
export { closeAuthSheet, openAuthSheet } from '../oauth/loopback'
export { APP_REVIEW_STUB_KEY } from '../ai/app-review-demo'
export {
  DEFAULT_OPENAI_COMPATIBLE_BASE_URL,
  DEFAULT_OPENAI_COMPATIBLE_MODEL,
  isHttpBaseUrl,
  isPlainHttpRemoteBaseUrl,
  normalizeOpenAICompatibleBaseUrl,
  OPENAI_COMPATIBLE_PROVIDER_ID,
} from '../ai/openai-compatible'
export { setSecret, getSecret, deleteSecret } from '../secrets/keychain'
export {
  KEY_HINT_LENGTH,
  TRANSCRIPTION_PROVIDERS,
  configuredTranscriptionProviders,
  apiKeyHint,
  withAiProviderAdded,
  withAiProviderRemoved,
  defaultAiProvider,
  pickTranscriptionConfig,
  type AiProvidersState,
  type TranscriptionConfig,
  type TranscriptionProvider,
} from '../ai/provider-config'
export {
  chatModelOptions,
  resolveChatModel,
  type ChatModelOption,
  type ChatModelSelection,
  type LiveModelLists,
} from '../ai/chat/model-options'
export { listCliModels } from '../ai/cli-models'
export { listConfiguredModels, listHostedModels } from '../ai/hosted-models'
export {
  validateApiKey,
  type ApiKeyValidation,
  type ApiKeyValidationInput,
} from '../ai/validate-key'
export {
  assertCloudAllowed,
  cloudSafeAssetDescription,
  cloudSafeGraphContext,
  cloudSafeNoteContent,
  cloudSafeNoteListings,
  cloudSafeSearchHits,
  cloudSafeSelection,
  cloudSafeTagListings,
  isPrivateNoteError,
  PrivateNoteError,
  type CloudAssetDescription,
  type CloudGraphContext,
  type CloudNoteContent,
  type CloudNoteListing,
  type CloudSafe,
  type CloudSearchHit,
  type CloudSendable,
  type CloudTagListing,
  type TagListingCandidate,
} from '../ai/checkers'
export {
  applyNoteEdit,
  buildNoteTools,
  formatPropertyPreview,
  MAX_DAILY_NOTE_DAYS,
  PRIVATE_NOTE_EDIT_ERROR,
  TAG_DEFINITION_UNMARKED_ERROR,
  TAG_SCHEMA_COMPUTED_ERROR,
  TAG_SCHEMA_DUPLICATE_KEY_ERROR,
  TAG_SCHEMA_KEY_ERROR,
  TAG_SCHEMA_RENAME_ERROR,
  TAG_SCHEMA_UNCHANGED_ERROR,
  resolveTagSchema,
  type EditNoteOutput,
  type ListDailyNotesOutput,
  type ListRecentNotesOutput,
  type NoteEdit,
  type NoteEditDecision,
  type NoteEditResult,
  type NoteHitSummary,
  type NoteToolCall,
  type NoteToolDeps,
  type NoteToolResult,
  type NoteTools,
  type ReadAssetSummary,
  type ReadNoteSummary,
  type SearchNotesOutput,
  type SetTagSchemaOutput,
} from '../ai/chat/tools'
export {
  MEMORY_TOOL_NAMES,
  type MemoryToolName,
  type MemoryWriteOutput,
} from '../ai/chat/memory-tools'
export {
  MAX_NOTE_CONTENT_CHARS,
  MAX_READ_NOTES,
  type ReadNoteResult,
  type ReadNotesOutput,
} from '../ai/chat/read-notes'
export {
  MAX_ASSET_DESCRIPTION_CHARS,
  MAX_READ_ASSETS,
  type ReadAssetResult,
  type ReadAssetsOutput,
} from '../ai/chat/read-assets'
export { chatSystemPrompt, type SystemPromptInput } from '../ai/chat/system-prompt'
export {
  isSafeNoteDirectivePath,
  noteDirectiveTitle,
  parseNoteDirectives,
  type NoteDirectiveSegment,
} from '../ai/chat/note-directives'
export {
  MAX_NOTE_MENTIONS,
  mentionContextBlock,
  noteMentionTargets,
  previewNoteMentions,
  resolveNoteMentions,
  type NoteMentionDeps,
  type NoteMentionPreview,
  type ResolvedNoteMention,
} from '../ai/chat/mentions'
export {
  recallContextBlock,
  recallForMessage,
  recallTermsFromMessage,
  RECALL_MAX_HITS,
  type RecallDeps,
} from '../ai/chat/recall'
export { type RecallHit } from '../indexing'
export {
  loadChatGraphContext,
  MAX_CONTEXT_TAGS,
  type GraphContextDeps,
} from '../ai/chat/graph-context'
export {
  streamChat,
  type ChatSteering,
  type ChatStreamEvent,
  type StreamChatOptions,
} from '../ai/chat/stream-chat'
export { withAgentRunLock } from '../ai/agent-run-lock'
export {
  acquireAgentRunLease,
  inflightRoutineRun,
  markRoutineRunFinished,
  markRoutineRunStarted,
  releaseAgentRunLease,
  resetAgentRunLeases,
  subscribeNativeRoutineTick,
  NATIVE_ROUTINE_TICK_EVENT,
  type InflightRoutineRun,
} from '../ai/agent-runtime'
export {
  loadAgentContext,
  listAgentProfiles,
  createAgentProfile,
  ensureUserMemoryNote,
  agentContextPromptLines,
  agentSoulPath,
  agentMemoryPath,
  ensureSharedMemoryNotes,
  parsePendingMemory,
  withoutPendingProposal,
  AGENTS_DIR,
  AGENT_USER_MEMORY_PATH,
  AGENT_SHARED_FACTS_PATH,
  AGENT_SHARED_LOG_PATH,
  AGENT_PENDING_MEMORY_PATH,
  DEFAULT_AGENT_SLUG,
  AGENT_SOUL_MAX_CHARS,
  AGENT_USER_MEMORY_MAX_CHARS,
  AGENT_MEMORY_MAX_CHARS,
  type AgentFile,
  type AgentProfile,
  type AgentPromptContext,
  type PendingMemoryProposal,
} from '../ai/agent-profiles'
export {
  agentRoutineSchema,
  agentRoutinesSchema,
  appendRoutineRun,
  collectionEventKind,
  collectionEventPromptSuffix,
  interruptedRoutineRun,
  isClockSchedule,
  isEventSchedule,
  latestOccurrenceMs,
  routineFailureUpdate,
  routineIsDue,
  routineRetryDelayMs,
  routinesMatchingCollectionEvent,
  INTERRUPTED_ROUTINE_RUN_ERROR,
  instantiateRoutinePreset,
  MEMORY_CURATOR_PRESET,
  WEEKLY_REVIEW_PRESET,
  ROUTINE_MAX_CONSECUTIVE_FAILURES,
  STOPPED_ROUTINE_RUN_ERROR,
  ROUTINE_RETRY_BASE_MS,
  ROUTINE_RUN_HISTORY_LIMIT,
  ROUTINE_RUN_SUFFIX,
  type AgentRoutine,
  type AgentRoutinePreset,
  type ClockSchedule,
  type CollectionEventKind,
  type EventSchedule,
  type RoutineRun,
  type RoutineSchedule,
} from '../ai/agent-routines'
export {
  decideScriptTick,
  ROUTINE_SCRIPT_TIMEOUT_MS,
  runRoutineScriptTick,
  type ScriptTickDecision,
  type ScriptTickOutcome,
} from '../ai/routine-script'
export { journalTailDigest, memoryDigest, type MemoryDigest } from '../ai/memory-digest'
export {
  isMemoryPath,
  scanChangedMemoryPaths,
  scanMemoryContent,
  type MemoryScanFinding,
} from '../ai/memory-scan'
export {
  claudeMcpConfigJson,
  codexMcpConfigArgs,
  mcpSecretName,
  mcpServerSchema,
  mcpServersSchema,
  resolveMcpServers,
  type McpServer,
  type McpTransport,
  type ResolvedMcpServer,
} from '../ai/mcp'
export { agentCliPrompt } from '../ai/agent-cli-input'
export {
  checkAgentCli,
  type AgentCliAuthStatus,
  type AgentCliBinary,
  type AgentCliChunk,
} from '../ai/agent-cli'
export { agentCliFailureMessage, isAgentCliRuntimeFailure } from '../ai/agent-cli-failure'
export {
  claudeCliArgs,
  claudeCliSettingsJson,
  claudeCliSystemPrompt,
  claudeStreamJsonUserLine,
  streamClaudeCliChat,
  CLAUDE_CLI_DEFAULT_MODEL,
  type StreamCliChatOptions,
} from '../ai/claude-cli'
export {
  claudeLoginStatus,
  runClaudeLogin,
  claudeLogout,
  claudeCliErrorMessage,
  CLAUDE_INSTALL_COMMAND,
  CLAUDE_MISSING_MESSAGE,
  CLAUDE_SIGNED_OUT_MESSAGE,
} from '../ai/claude-auth'
export {
  codexLoginStatus,
  runCodexLogin,
  codexLogout,
  type CodexCliParseState,
  codexAppServerHandshakePrompt,
  codexCliArgs,
  codexCliFilesystemToml,
  codexCliSystemPrompt,
  parseCodexCliLine,
  streamCodexCliChat,
  CODEX_CLI_DEFAULT_MODEL,
} from '../ai/codex-cli'
export {
  cursorCliArgs,
  cursorCliPermissionsJson,
  cursorCliSystemPrompt,
  parseCursorCliLine,
  streamCursorCliChat,
  CURSOR_CLI_DEFAULT_MODEL,
} from '../ai/cursor-cli'
export {
  chatProviderCanSteer,
  checkCliAgentProvider,
  cliProviderSteerMode,
  cliProviderSupportsEdits,
  cliProviderSupportsMcp,
  isCliAgentProvider,
  isFileChatProvider,
  cliChatRunsKoreTools,
  streamCliAgentChat,
  type CliAgentProviderId,
} from '../ai/cli-providers'
export { chatToMarkdown } from '../ai/chat/export'
export {
  BUILT_IN_AI_PROMPTS,
  chatStarterPrompts,
  filterAiPrompts,
  renderSelectionPrompt,
} from '../ai/selection-prompts'
export {
  transformSelection,
  type TransformSelectionOptions,
  type TransformStreamEvent,
} from '../ai/transform-selection'
export {
  agentStepTree,
  describeClaudeToolCall,
  summarizeClaudeToolResult,
  type AgentStep,
  type AgentStepKind,
  type AgentStepNode,
  type AgentStepOutcome,
} from '../ai/chat/agent-steps'
export {
  appendEvent,
  buildHistory,
  isToolPending,
  conversationContextNotes,
  NO_REPLY_NOTICE,
  settleNoteEdit,
  STEER_INTERRUPTED,
  userMessage,
  type AssistantPart,
  type ChatAttachment,
  type ChatTurn,
  type ContextNote,
} from '../ai/chat/transcript'
export {
  deleteChatConversation,
  renameChatConversation,
  listChatConversations,
  loadChatMessages,
  saveChatMessage,
  type ChatConversation,
} from '../ai/chat/store'
export {
  deleteChatAttachmentFiles,
  persistChatAttachmentFile,
  readChatAttachmentDataUrl,
} from '../ai/chat/attachment-files'
export {
  attachmentKindLabel,
  CHAT_ATTACHMENT_ACCEPT,
  chatAttachmentMediaType,
  isImageMediaType,
  isPortableImageType,
  MAX_ATTACHMENT_BYTES,
} from '../ai/chat/attachment-types'
export {
  estimateTokens,
  fitToContextWindow,
  type ContextWindowOptions,
} from '../ai/chat/context-window'
export type { ModelMessage as ChatModelMessage } from 'ai'
export { base64ToBytes } from '../lib/base64'
export { isTranscriptionRejected, TranscriptionRejectedError } from '../ai/transcribe-http'
export {
  transcribeAudio,
  transcriptionModelFor,
  DEFAULT_TRANSCRIPTION_MODELS,
  TRANSCRIPTION_MODEL_OPTIONS,
  type TranscriptionRequest,
} from '../ai/transcribe'
export {
  audioMemoFromPath,
  audioMemoIdentity,
  audioMemoPartFromPath,
  audioMemoPartPath,
  captureAudioMemo,
  captureAudioMemoPart,
  isSilentStop,
  listPendingAudioMemoSessions,
  reconcileAudioMemos,
  type AudioMemoIdentity,
  type CaptureAudioMemoInput,
  type CaptureAudioMemoOutcome,
  type CaptureAudioMemoPartInput,
  type ReconcileAudioMemosInput,
  type ReconcileAudioMemosOutcome,
  type ReconcileStop,
} from '../actions/audio-memo'
export {
  AUDIO_MEMO_MAX_DURATION_MS,
  AUDIO_MEMO_SEGMENT_MS,
  type AudioMemoSession,
  type SegmentTranscriber,
} from '../actions/audio-memo-session'
export {
  DAILY_WIDGET_TASK_LIMIT,
  dailyWidgetSnapshot,
  readDailyWidgetSnapshot,
  type DailyWidgetSnapshot,
} from '../actions/daily-widget'
export {
  isOnDeviceTranscriptionUnavailable,
  createNativeOnDeviceTranscriber,
  OnDeviceTranscriptionUnavailableError,
} from '../ai/transcribe-on-device'
export {
  captureAckSchema,
  captureEnvelopeSchema,
  captureWireMessageSchema,
  inboxEnvelopeSchema,
  textCaptureEnvelopeSchema,
  textCaptureKindSchema,
  textCaptureSourceSchema,
  TEXT_CAPTURE_MAX_LENGTH,
  type CaptureAck,
  type CaptureEnvelope,
  type CaptureSource,
  type CaptureWireMessage,
  type InboxEnvelope,
  type TextCaptureEnvelope,
  type TextCaptureKind,
  type TextCaptureSource,
} from '../actions/capture-envelope'
export {
  captureFromPath,
  captureIdentity,
  captureNoteMeta,
  drainCaptureInbox,
  isCaptureSpoolPath,
  listPendingCaptures,
  reconcileCaptureEnrichment,
  type CaptureIdentity,
  type CaptureNoteMeta,
  type CaptureStatus,
  type DrainCaptureInboxInput,
  type DrainCaptureInboxOutcome,
  type ReconcileCaptureEnrichmentInput,
  type ReconcileCaptureEnrichmentOutcome,
} from '../actions/capture'
export { parsePageMeta, scrapePageMeta, type PageMeta } from '../actions/meta-scrape'
export {
  parseLinkPreview,
  parseXLinkPreview,
  loadLinkPreview,
  setLinkPreviewStore,
  LINK_PREVIEW_MAX_AGE_MS,
  type LinkPreview,
  type LinkPreviewStore,
  type StoredLinkPreview,
  type PageLinkPreview,
  type PostLinkPreview,
} from '../actions/link-preview'
export { xPostId, type LinkPreviewProvider } from '../actions/link-preview-providers'
export { resolveXPostEmbed, resolveYouTubeEmbed } from '../actions/post-embed'
export { linkUnlinkedMention, type LinkMentionOutcome } from '../actions/link-mention'
export {
  calendarAuthorizationStatus,
  canReadCalendars,
  requestCalendarAccess,
  listCalendars,
  listCalendarEvents,
  subscribeCalendarChanged,
  calendarAuthorizationStatusSchema,
  calendarInfoSchema,
  calendarAttendeeSchema,
  calendarEventSchema,
  type CalendarAuthorizationStatus,
  type CalendarInfo,
  type CalendarAttendee,
  type CalendarEvent,
} from '../calendar/commands'
export { displayEvents, isDeclinedByUser, defaultAttendees, dayRange } from '../calendar/events'
export {
  addMeetingToDaily,
  meetingLine,
  MEETINGS_HEADING,
  type AddMeetingInput,
  type AddMeetingOutcome,
  type MeetingLineAttendee,
  type MeetingAttendee,
} from '../actions/add-meeting'
export {
  resolveMeetingAttendees,
  resolveMeetingAttendeeTargets,
  type ResolvedMeetingAttendee,
} from '../actions/resolve-attendees'
export {
  describePage,
  isDescriptionRejected,
  DescriptionRejectedError,
  type DescribePageRequest,
} from '../ai/describe-page'
export {
  isAssetDescriptionRejected,
  AssetDescriptionRejectedError,
  type AssetKind,
  type DescribeAssetRequest,
} from '../ai/describe-asset'
export {
  buildDescriptionSource,
  classifyAsset,
  isEligibleAssetPath,
  reconcileAssetDescriptions,
  readManagedDescription,
  type AssetDescriptionMeta,
  type AssetDescriptionMode,
  type AssetVerdict,
  type ReconcileAssetDescriptionsInput,
  type ReconcileAssetDescriptionsOutcome,
} from '../actions/asset-description'

export {
  collectResourceLink,
  collectResourceFile,
  resourceUrl,
  resourceFileKind,
  type ResourceOrigin,
} from '../actions/resource-collection'
export { fetchLinkText, saveLinkText, type LinkText } from '../actions/link-text'
export {
  AGENT_IDLE_AFTER_MS,
  AGENT_READ_GLOW_MS,
  agentPresenceChangesWithTime,
  agentPresenceClockKey,
  createAgentPresenceStore,
  type AgentPresence,
  type AgentPresenceEvent,
  type AgentPresenceStore,
  type AgentStatus,
  type AgentWrite,
} from '../ai/agent-presence'
export {
  agentActivitySince,
  agentDisplayName,
  parseAgentActivity,
  type AgentActivityChunk,
} from '../ai/agent-activity'
export {
  AGENT_SHOW_EXPIRES_MS,
  AGENT_SHOW_TYPING_GRACE_MS,
  createAgentShowStore,
  type AgentShow,
  type AgentShowStore,
} from '../ai/agent-show'
