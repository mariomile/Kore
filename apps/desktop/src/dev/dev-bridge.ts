import {
  aiKeySecretName,
  APP_REVIEW_STUB_KEY,
  indexedNoteSchema,
  KoreError,
  type AppPlatform,
  type IpcBridge,
} from '@kore/core'
import { z } from 'zod'
import { agentInkDemoActivity, agentInkDemoBlame, agentInkDemoOn } from '@/dev/agent-ink-demo'
import type { DevFileStore } from '@/dev/dev-file-store'
import type { DevIndexDb } from '@/dev/dev-index-db'

/** The fixed fake graph root the dev bridge reports (mirrors `mobile_storage`). */
export const DEV_GRAPH_ROOT = '/dev-graph'

/** Everything the command router needs; assembled by `installDevBridge`. */
export interface DevBridgeBackend {
  /** The platform `app_platform` reports (the `?platform=` override value). */
  platform: AppPlatform
  files: DevFileStore
  index: DevIndexDb
  /** Attachments the vault starts with (base64 by vault path), as if written this session. */
  assets?: ReadonlyMap<string, string>
}

const dbQueryArgsSchema = z.object({ sql: z.string(), params: z.array(z.unknown()) })
const pathArgsSchema = z.object({ path: z.string() })
const writeArgsSchema = z.object({ path: z.string(), contents: z.string() })
const createArgsSchema = writeArgsSchema.extend({ generation: z.number().int().nonnegative() })
const moveArgsSchema = z.object({ from: z.string(), to: z.string() })
const moveRequestArgsSchema = z.object({
  request: z.object({ from: z.string(), to: z.string() }),
})
const metaArgsSchema = z.object({ key: z.string(), value: z.string() })
const touchArgsSchema = z.object({
  entries: z.array(z.object({ path: z.string(), mtime: z.number() })),
})
const resolveArgsSchema = z.object({
  rows: z.array(
    z.object({
      tagKey: z.string(),
      resolvedJson: z.string(),
      publicResolvedJson: z.string().nullable(),
      descendantsJson: z.string(),
      publicDescendantsJson: z.string(),
    }),
  ),
})
const applyArgsSchema = z.object({ note: indexedNoteSchema })
const applyBatchArgsSchema = z.object({ notes: z.array(indexedNoteSchema) })
const removeBatchArgsSchema = z.object({ paths: z.array(z.string()) })
const settingsArgsSchema = z.object({ settings: z.record(z.string(), z.unknown()) })
const workspaceLayoutArgsSchema = z.object({ layout: z.record(z.string(), z.unknown()) })
const secretNameArgsSchema = z.object({ name: z.string() })
const secretSetArgsSchema = z.object({ name: z.string(), value: z.string() })
const chatSaveArgsSchema = z.object({
  conversation: z.object({
    id: z.string(),
    title: z.string(),
    createdMs: z.number(),
    updatedMs: z.number(),
  }),
  message: z.object({
    id: z.string(),
    conversationId: z.string(),
    userText: z.string(),
    attachments: z.string(),
    parts: z.string(),
    responseMessages: z.string(),
    createdMs: z.number(),
  }),
})
const chatDeleteArgsSchema = z.object({ id: z.string() })
const chatRenameArgsSchema = z.object({ id: z.string(), title: z.string() })
const browserArgsSchema = z.object({ url: z.url() })
const leaseArgsSchema = z.object({ leaseId: z.number() })
const inflightMarkArgsSchema = z.object({
  generation: z.number(),
  routineId: z.string(),
  startedMs: z.number(),
})

/**
 * The in-browser stand-in for the Rust shell (dev builds only): answers the
 * command surface the desktop and mobile trees exercise from an in-memory
 * file map and the wasm SQLite index. The in-memory graph has one fixed
 * generation (`1`); the
 * no-clobber note-create command validates that value before touching the
 * store, matching its native race-safety contract.
 *
 * Anything unimplemented rejects loudly with the command name — a surface
 * quietly rendering empty because a stub answered wrong is worse than an
 * error naming the gap.
 */
export function createDevBridge(backend: DevBridgeBackend): IpcBridge {
  const { platform, files, index } = backend
  const graphInfo = { root: DEV_GRAPH_ROOT, name: 'Dev Graph', generation: 1 }
  // A pre-wired App Review demo provider: `sk-demo` streams a canned local
  // reply, so the chat surface is reachable in plain-browser previews. The
  // add-provider flow cannot persist here — the settings load settles as
  // 'failed' before this async bridge install lands — so the harness seeds
  // one instead of asking the user to add it.
  const demoProvider = { id: 'dev-demo', provider: 'openai', model: 'gpt-5.6-sol', keyHint: 'demo' }
  let settingsDocument: Record<string, unknown> = {
    // `?onboarding` shows the mobile first-run screen instead of skipping it.
    mobileOnboarded:
      typeof window === 'undefined' ||
      !new URLSearchParams(window.location.search).has('onboarding'),
    aiProviders: [demoProvider],
    defaultAiProviderId: demoProvider.id,
  }
  let workspaceLayoutDocument: Record<string, unknown> = {}
  const assets = new Map<string, string>(backend.assets)
  // The vault-root `.kore.json` (shared integration settings), in memory.
  let vaultSettings: string | null = null
  // In-memory keychain stand-in so the AI-provider settings flow (and chat,
  // against a CORS-permissive provider) works end-to-end in the harness.
  const secrets = new Map<string, string>([[aiKeySecretName(demoProvider.id), APP_REVIEW_STUB_KEY]])
  // TDR 0007 stand-ins: the run lock is honestly FIFO (one JS context, so
  // effectively uncontended), and the in-flight slot lives in memory — a
  // reload clears it, which in a browser harness is the truthful "no
  // previous process" answer.
  const runLock = {
    next: 1,
    held: null as number | null,
    queue: [] as { id: number; grant: () => void }[],
  }
  let inflightRoutine: { routineId: string; startedMs: number } | null = null

  async function invoke(command: string, args: Record<string, unknown>): Promise<unknown> {
    switch (command) {
      case 'app_version':
        return '0.0.0-dev'
      case 'app_platform':
        return platform
      // A browser tab has no hidden launch window to reveal.
      case 'reveal_main_window':
        return null
      // Browser previews cannot observe native memory or process ownership.
      case 'memory_report':
        return {
          pid: 0,
          rssKb: null,
          footprintBytes: null,
          peakFootprintBytes: null,
          processTableAvailable: false,
          helpers: [],
          helpersRssKb: 0,
        }
      case 'background_task_begin':
        // Browser previews are never suspended like an iOS process, so the
        // native finite-length assertion is honestly unavailable.
        return null
      case 'plugin:keyboard|haptic':
        return null

      case 'mobile_storage':
        // No iCloud in a plain browser — the dev harness exercises the
        // local-storage path (and, via `mobileOnboarded` above, skips
        // onboarding entirely).
        return { localRoot: DEV_GRAPH_ROOT, icloudDocumentsRoot: null, icloudGraphRoots: [] }
      case 'mobile_storage_local':
        return DEV_GRAPH_ROOT
      case 'icloud_download_pending':
      case 'icloud_request_downloads':
        return 0
      case 'graph_open':
      case 'graph_create':
        return graphInfo
      case 'recent_graphs':
        // One seeded recent so the desktop chooser has something to open —
        // the browser has no folder picker, so this is the only entry point.
        return [{ root: graphInfo.root, name: graphInfo.name, openedMs: Date.now() }]
      case 'icloud_status':
        // No iCloud container in a browser; the chooser's iCloud card hides.
        return { available: false, documentsRoot: null, existingGraphRoots: [] }
      case 'embed_status':
        // `failed` is the designed recoverable "unavailable" state — semantic
        // search surfaces show it honestly instead of offering a download.
        return { status: 'failed', message: 'embeddings are unavailable in browser dev' }
      case 'obsidian_config_read':
        // Hidden files never list as notes, but a seed can still carry them.
        return {
          dailyNotes: files.read('.obsidian/daily-notes.json'),
          app: files.read('.obsidian/app.json'),
          templates: files.read('.obsidian/templates.json'),
          templater: files.read('.obsidian/plugins/templater-obsidian/data.json'),
          periodicNotes: files.read('.obsidian/plugins/periodic-notes/data.json'),
          communityPlugins: files.read('.obsidian/community-plugins.json'),
        }
      case 'list_attachments':
        return [...assets].map(([path, contents]) => ({
          path,
          size: Math.floor((contents.length * 3) / 4),
          modifiedMs: 0,
        }))
      case 'vault_scan_stats':
        return { notes: files.list().length, attachments: 0, skipped: 0 }
      case 'forget_recent':
      case 'capture_host_register':
      case 'watch_start':
      case 'watch_stop':
      case 'background_task_end':
      case 'quit_confirm':
      case 'flush_windows':
      case 'toggle_devtools':
      case 'workspace_state_write':
        return null
      case 'vault_settings_read':
        if (vaultSettings === null) {
          throw new KoreError('notFound', 'no .kore.json in this vault')
        }
        return vaultSettings
      case 'vault_settings_write':
        vaultSettings = z.object({ contents: z.string() }).parse(args).contents
        return null
      case 'capture_inbox_list':
      // A plain browser has no home folder to browse: the Library shelf hides.
      case 'library_roots':
        return []
      case 'agent_run_lock_acquire': {
        const id = runLock.next++
        if (runLock.held === null && runLock.queue.length === 0) {
          runLock.held = id
          return id
        }
        await new Promise<void>((grant) => {
          runLock.queue.push({ id, grant })
        })
        return id
      }
      case 'agent_run_lock_release': {
        const { leaseId } = leaseArgsSchema.parse(args)
        if (runLock.held === leaseId) {
          // Hand over before granting: a sync acquire between the two must
          // see the lock as taken.
          const next = runLock.queue.shift()
          runLock.held = next?.id ?? null
          next?.grant()
        } else {
          runLock.queue = runLock.queue.filter((waiter) => waiter.id !== leaseId)
        }
        return null
      }
      case 'agent_run_lock_reset':
        // One window in the harness: a fresh context clears everything.
        runLock.held = null
        runLock.queue = []
        return null
      case 'routine_run_mark_started': {
        const marked = inflightMarkArgsSchema.parse(args)
        inflightRoutine = { routineId: marked.routineId, startedMs: marked.startedMs }
        return null
      }
      case 'routine_run_mark_finished':
        inflightRoutine = null
        return null
      case 'routine_run_inflight':
        return inflightRoutine
      case 'pty_open':
      case 'pty_write':
      case 'pty_ack':
      case 'pty_resize':
      case 'pty_close':
        throw new KoreError('unknown', 'the in-app terminal is desktop-only')
      case 'browser_embed_show':
      case 'browser_embed_bounds':
      case 'browser_embed_hide':
      case 'browser_embed_close':
      case 'browser_embed_navigate':
      case 'browser_embed_back':
      case 'browser_embed_forward':
      case 'browser_embed_reload':
      case 'browser_embed_open':
      case 'browser_embed_read':
        throw new KoreError('unknown', 'the embedded browser is desktop-only')
      case 'open_browser_window': {
        // No secondary Tauri windows in a plain browser — a popup tab is the
        // honest stand-in for the in-app browser window.
        const { url } = browserArgsSchema.parse(args)
        window.open(url, '_blank', 'noopener,noreferrer')
        return null
      }
      case 'capture_shared_inbox_relay':
        // No share-extension App Group inbox in a browser; nothing to relay.
        return 0
      case 'share_targets_write':
        // No App Group container in a browser; the share sheet list has no reader.
        return null

      case 'note_read': {
        const { path } = pathArgsSchema.parse(args)
        const contents = files.read(path)
        if (contents === null) {
          throw new KoreError('notFound', `no such note: ${path}`)
        }
        return contents
      }
      case 'note_read_local': {
        // The in-memory store has no iCloud, so a note is never evicted.
        const { path } = pathArgsSchema.parse(args)
        const contents = files.read(path)
        if (contents === null) {
          throw new KoreError('notFound', `no such note: ${path}`)
        }
        return { kind: 'content', content: contents }
      }
      case 'note_write': {
        const { path, contents } = writeArgsSchema.parse(args)
        return files.write(path, contents)
      }
      case 'note_create': {
        const { path, contents, generation } = createArgsSchema.parse(args)
        if (generation !== graphInfo.generation) {
          throw new KoreError('io', 'the graph changed since this command was issued; dropping it')
        }
        return files.create(path, contents)
      }
      case 'note_exists':
        return files.exists(pathArgsSchema.parse(args).path)
      case 'note_delete': {
        files.remove(pathArgsSchema.parse(args).path)
        return null
      }
      case 'list_files':
        return files.list()
      case 'list_folders':
        return files.listFolders()
      case 'folder_create': {
        const { path } = pathArgsSchema.parse(args)
        if (!files.createFolder(path)) {
          throw new KoreError('io', `cannot create folder: ${path} already exists`)
        }
        return null
      }
      case 'folder_move': {
        const { from, to } = z.object({ from: z.string(), to: z.string() }).parse(args)
        if (!files.moveFolder(from, to)) {
          throw new KoreError('io', `cannot move folder: ${from} -> ${to}`)
        }
        return null
      }
      case 'folder_delete': {
        const { path } = pathArgsSchema.parse(args)
        if (!files.removeFolder(path)) {
          throw new KoreError('notFound', `folder not found: ${path}`)
        }
        return null
      }
      case 'folder_reveal':
        return null
      case 'dir_list':
        return files.listDir(z.object({ dir: z.string() }).parse(args).dir)
      case 'note_move_indexed': {
        const {
          request: { from, to },
        } = moveRequestArgsSchema.parse(args)
        if (!files.exists(from)) {
          throw new KoreError('notFound', `cannot move note: ${from} does not exist`)
        }
        if (files.exists(to)) {
          throw new KoreError('io', `cannot move note: ${to} already exists`)
        }
        // Index first: it can refuse (occupied path), and a refused move must
        // leave the file untouched — the in-memory stand-in for Rust's
        // file+rows transaction.
        index.moveNote(from, to)
        files.move(from, to)
        return null
      }

      case 'asset_write': {
        const { path, contentsBase64 } = z
          .object({ path: z.string(), contentsBase64: z.string() })
          .parse(args)
        assets.set(path, contentsBase64)
        return null
      }
      case 'asset_read': {
        const { path } = pathArgsSchema.parse(args)
        const contents = assets.get(path)
        if (contents === undefined) {
          throw new KoreError('notFound', `asset not found: ${path}`)
        }
        return contents
      }
      case 'asset_open':
        return null
      case 'asset_pdf_pages':
        return []
      case 'asset_reveal':
        return null

      case 'db_query': {
        const { sql, params } = dbQueryArgsSchema.parse(args)
        return index.query(sql, params)
      }
      case 'db_query_batch': {
        const { queries } = z.object({ queries: z.array(dbQueryArgsSchema) }).parse(args)
        return queries.map(({ sql, params }) => index.query(sql, params))
      }
      case 'index_open':
        return 1
      case 'index_apply': {
        index.applyNote(applyArgsSchema.parse(args).note)
        return null
      }
      case 'index_apply_batch': {
        for (const note of applyBatchArgsSchema.parse(args).notes) {
          index.applyNote(note)
        }
        return null
      }
      case 'index_remove': {
        index.removeNote(pathArgsSchema.parse(args).path)
        return null
      }
      case 'index_remove_batch': {
        for (const path of removeBatchArgsSchema.parse(args).paths) {
          index.removeNote(path)
        }
        return null
      }
      case 'index_move': {
        const { from, to } = moveArgsSchema.parse(args)
        index.moveNote(from, to)
        return null
      }
      case 'index_touch': {
        for (const entry of touchArgsSchema.parse(args).entries) {
          index.touchNote(entry.path, entry.mtime)
        }
        return null
      }
      case 'index_tag_types_resolve': {
        index.setTagTypeResolutions(resolveArgsSchema.parse(args).rows)
        return null
      }
      case 'index_reconcile_scan':
        return reconcileScan(files, index)
      case 'index_clear': {
        index.clear()
        return null
      }
      case 'index_meta_set': {
        const { key, value } = metaArgsSchema.parse(args)
        index.setMeta(key, value)
        return null
      }

      case 'settings_load':
        return settingsDocument
      case 'settings_save': {
        settingsDocument = settingsArgsSchema.parse(args).settings
        return null
      }
      case 'workspace_layout_load':
        return workspaceLayoutDocument
      case 'workspace_layout_save': {
        workspaceLayoutDocument = workspaceLayoutArgsSchema.parse(args).layout
        return null
      }
      case 'secret_get':
        return secrets.get(secretNameArgsSchema.parse(args).name) ?? null
      case 'secret_set': {
        const { name, value } = secretSetArgsSchema.parse(args)
        secrets.set(name, value)
        return null
      }
      case 'secret_delete': {
        secrets.delete(secretNameArgsSchema.parse(args).name)
        return null
      }

      // No bundled CLI in the browser harness: no agent has proposed anything.
      case 'proposals_run':
        if (args.action === 'list') {
          return []
        }
        throw new KoreError('notFound', 'dev bridge: no proposals')

      // "Open from GitHub" in the browser harness: nothing is downloaded —
      // the chooser then opens the demo vault like any other open.
      case 'git_clone':
        return null

      case 'agent_activity_since':
        // No `kore mcp` beside the dev bridge; `?agentDemo` scripts presence.
        return { text: '', offset: 0 }
      case 'git_status':
        return {
          initialized: false,
          branch: null,
          remoteUrl: null,
          ahead: 0,
          behind: 0,
          inProgress: false,
        }

      // No repository in the browser harness — restore's pre-snapshot is a
      // clean no-op, exactly like a native graph with nothing to commit.
      case 'git_commit_all':
        return { committed: false, sha: null, ahead: 0, skippedLargeFiles: [] }

      // A canned two-version timeline per existing note, so the history UI
      // is exercisable in the browser harness: "dev-head" is the note as it
      // stands; "dev-first" is a synthesized earlier draft.
      // `?agentInk` scripts a history where agents worked while you were away.
      case 'git_activity':
        if (!agentInkDemoOn()) throw new KoreError('notFound', 'dev bridge: no backup')
        return agentInkDemoActivity()
      case 'git_blame': {
        if (!agentInkDemoOn()) throw new KoreError('notFound', 'dev bridge: no backup')
        const { path, content } = z.object({ path: z.string(), content: z.string() }).parse(args)
        return agentInkDemoBlame(path, content)
      }

      case 'git_note_history': {
        const { path } = pathArgsSchema.parse(args)
        if (files.read(path) === null) {
          return []
        }
        const now = Date.now()
        return [
          { commit: 'dev-head', timeMs: now - 60_000, summary: `Update ${path}` },
          { commit: 'dev-first', timeMs: now - 86_400_000, summary: `Create ${path}` },
        ]
      }
      case 'git_note_version': {
        const { commit, path } = z.object({ commit: z.string(), path: z.string() }).parse(args)
        const current = files.read(path)
        if (current === null) {
          throw new KoreError('notFound', `${path} is not in version ${commit}`)
        }
        if (commit === 'dev-head') {
          return current
        }
        return `${current.trimEnd()}\n\nA line the later edit removed.\n`
      }

      case 'calendar_authorization_status':
      case 'contacts_authorization_status':
        return 'denied'
      case 'calendar_list_calendars':
      case 'calendar_list_events':
      case 'contacts_lookup_by_email':
      case 'contacts_lookup_by_name':
        return []

      case 'chat_message_save': {
        const { conversation, message } = chatSaveArgsSchema.parse(args)
        index.saveChatMessage(conversation, message)
        return null
      }
      case 'chat_conversation_delete': {
        index.deleteChatConversation(chatDeleteArgsSchema.parse(args).id)
        return null
      }
      case 'chat_conversation_rename': {
        const { id, title } = chatRenameArgsSchema.parse(args)
        index.renameChatConversation(id, title)
        return null
      }
      case 'quick_capture_show':
      case 'quick_capture_hide':
        return null
      case 'capture_meta_fetch':
        // The browser harness has no network. Answering with a canned page
        // keeps link previews renderable in the dev preview — the same shape
        // the real scrape parses.
        return devPageHtml(String(args.url ?? ''))
      case 'capture_oembed_fetch':
        // Link previews ask X's syndication endpoint for posts; answer with a
        // canned post so the dev preview draws the post card offline.
        return devOEmbedJson(String(args.url ?? ''))
      case 'capture_data_fetch':
        // Video transcripts need YouTube; the harness is offline, which is
        // exactly what a real fetch reports when there is no network.
        throw new KoreError('network', 'dev bridge: no network for capture_data_fetch')

      case 'mcp_client_servers':
        // No MCP client configs exist in the browser harness.
        return []

      case 'kit_script_status':
        // No Node in the browser harness (Plan 35): the kit's status is read
        // from AGENTS.md alone, always allowed, so Memory draws every state.
        return devKitStatus(files)
      case 'kit_upgrade': {
        const source = files.read('AGENTS.md')
        if (source === null) throw new KoreError('notFound', 'this vault has no cyber-brain kit')
        files.write(
          'AGENTS.md',
          source.replace(/cyber_brain:\s*"?[^"\n]*"?/, `cyber_brain: "${DEV_BUNDLED_KIT}"`),
        )
        return devKitStatus(files)
      }

      default:
        console.error(`[dev-bridge] unimplemented command "${command}"`, args)
        throw new KoreError('unknown', `dev bridge: unimplemented command "${command}"`)
    }
  }

  return {
    invoke,
    // Native event streams (watcher, embeddings, EventKit) don't exist in the
    // browser; subscriptions succeed and simply never fire. Local writes still
    // refresh the UI through core's in-process local-write echo. Plugin event
    // registrations get the same treatment, so the keyboard and recorder
    // hooks mount cleanly in the harness.
    listen: async () => () => {},
    listenPlugin: async () => {},
    // No custom URL scheme in a plain browser: an asset written this session
    // loads as a `data:` URL, anything else (the seeded vaults' attachments
    // are names only) resolves to null and renders as a missing image.
    assetUrl: (_generation, path) => {
      const contents = assets.get(path)
      return contents === undefined ? null : `data:${imageMimeType(path)};base64,${contents}`
    },
  }
}

const IMAGE_MIME_BY_EXTENSION: Record<string, string> = {
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
  svg: 'image/svg+xml',
  html: 'text/html',
  mp4: 'video/mp4',
  webm: 'video/webm',
  mp3: 'audio/mpeg',
  m4a: 'audio/mp4',
  wav: 'audio/wav',
}

function imageMimeType(path: string): string {
  const extension = path.slice(path.lastIndexOf('.') + 1).toLowerCase()
  return IMAGE_MIME_BY_EXTENSION[extension] ?? 'application/octet-stream'
}

/**
 * A stand-in page for `capture_meta_fetch`: the meta tags a link preview reads,
 * filled from the requested URL so every dev card is legibly about its link.
 */
function devPageHtml(url: string): string {
  let host = 'example.com'
  let path = ''
  try {
    const parsed = new URL(url)
    host = parsed.hostname.replace(/^www\./, '')
    path = parsed.pathname.replaceAll('/', ' ').trim()
  } catch {
    // A malformed URL never reaches the real primitive either; the defaults
    // still produce a parsable page.
  }
  const title = path === '' ? host : `${path} — ${host}`
  // A real http(s) image, since a preview only takes those: the harness's own
  // origin serves one, so the dev card shows a thumbnail without a network.
  const thumbnail = new URL('/vite.svg', window.location.origin).href
  return [
    '<!doctype html><html><head>',
    `<title>${title}</title>`,
    `<meta property="og:description" content="A seeded description for ${host}, so the dev preview shows the card exactly as the app draws it.">`,
    `<meta property="og:site_name" content="${host}">`,
    `<meta property="og:image" content="${thumbnail}">`,
    '</head><body></body></html>',
  ].join('')
}

const DEV_POST_TEXT =
  'A seeded post for the dev preview & its card.\n\nIt keeps line breaks, @mentions and links as written.'

/**
 * A stand-in for `capture_oembed_fetch`: a long post in the shape X's
 * syndication endpoint answers (cut, with a `note_tweet`), and its whole text
 * from the full-text endpoint, for any post the dev preview links to. Other
 * endpoints refuse, as an unknown oEmbed provider would.
 */
function devOEmbedJson(url: string): string {
  const fullText = /^https:\/\/api\.fxtwitter\.com\/status\/(\d+)$/.exec(url)
  if (fullText !== null) {
    return JSON.stringify({
      tweet: {
        id: fullText[1],
        text: `${DEV_POST_TEXT}\n\nThis last paragraph only reaches the card through the full text, as the rest of a long post does.`,
      },
    })
  }
  if (!url.startsWith('https://cdn.syndication.twimg.com/tweet-result')) {
    throw new KoreError('io', `dev bridge: no canned JSON for ${url}`)
  }
  const avatar = new URL('/vite.svg', window.location.origin).href
  const id = new URL(url).searchParams.get('id') ?? '1'
  return JSON.stringify({
    __typename: 'Tweet',
    id_str: id,
    text: 'A seeded post for the dev preview &amp; its card.\n\nIt keeps line breaks, @mentions and links as written. https://t.co/abc',
    display_text_range: [0, 104],
    created_at: '2026-11-05T09:30:00.000Z',
    favorite_count: 70,
    conversation_count: 28,
    retweet_count: 4,
    note_tweet: { id },
    entities: { hashtags: [], urls: [], user_mentions: [], symbols: [] },
    user: {
      id_str: '1',
      name: 'Kore Dev',
      screen_name: 'koredev',
      profile_image_url_https: avatar,
      verified: false,
      is_blue_verified: false,
      profile_image_shape: 'Circle',
    },
    edit_control: {
      edit_tweet_ids: [id],
      editable_until_msecs: '0',
      is_edit_eligible: false,
      edits_remaining: '0',
    },
    isEdited: false,
    isStaleEdit: false,
  })
}

/** Mirrors `MTIME_TRUST_AGE_MS` in core's hash.ts and Rust's scan.rs. */
const MTIME_TRUST_AGE_MS = 5_000

/**
 * The `index_reconcile_scan` stand-in: the same listing-vs-rows comparison
 * `src-tauri/src/db/scan.rs` runs natively, over the in-memory store. The
 * dev store never lists placeholders, so that arm has no mirror here.
 */
/** The kit the harness pretends to ship, so Memory can offer an update. */
const DEV_BUNDLED_KIT = '0.5'

function devKitStatus(files: DevFileStore) {
  const version = /^cyber_brain:\s*"?([^"\n]*)"?/m.exec(files.read('AGENTS.md') ?? '')?.[1]
  if (version === undefined) return null
  return {
    version,
    script: 'System/scripts/brain.mjs',
    trust: 'trusted',
    digest: 'dev'.padEnd(64, '0'),
    bundled: DEV_BUNDLED_KIT,
  }
}

function reconcileScan(files: DevFileStore, index: DevIndexDb) {
  const stored = new Map(
    index
      .query('SELECT path, mtime, file_hash FROM notes', [])
      .map((row) => [
        String(row['path']),
        { mtime: Number(row['mtime']), hash: String(row['file_hash']) },
      ]),
  )
  const now = Date.now()
  const listing = files.list()
  const onDisk = new Set(listing.map((file) => file.path))
  const candidates = []
  for (const file of listing) {
    const facts = stored.get(file.path)
    const settled = now - file.modifiedMs >= MTIME_TRUST_AGE_MS
    if (settled && facts !== undefined && facts.mtime === file.modifiedMs) {
      continue
    }
    candidates.push({
      path: file.path,
      modifiedMs: file.modifiedMs,
      storedMtime: facts?.mtime ?? null,
      storedHash: facts?.hash ?? null,
    })
  }
  const orphans = [...stored]
    .filter(([path]) => !onDisk.has(path))
    .map(([path, facts]) => ({ path, storedMtime: facts.mtime, storedHash: facts.hash }))
    .sort((first, second) => first.path.localeCompare(second.path))
  return { total: listing.length, candidates, orphans, stalePlaceholders: [] }
}
