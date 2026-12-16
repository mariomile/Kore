import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import type { ReactElement } from 'react'
import {
  cloudSafeGraphContext,
  type AiProviderConfig,
  type ChatModelSelection,
  type ChatStreamEvent,
  type CloudGraphContext,
  type CloudSafe,
  type GraphContextDeps,
  type GraphInfo,
  type Settings,
  type StreamChatOptions,
} from '@kore/core'
import { TooltipProvider } from '@/components/ui/tooltip'
import { ChatProvider, useChatSession } from '@/providers/chat-provider'
import { RouterProvider, useRouter } from '@/routing/router'
import { ChatScreen } from './chat-screen'
import { isModEvent } from '@meowdown/core'

/**
 * The chat view over a faked engine: the provider stack and screen are real,
 * `streamChat` is scripted. Covers the no-provider call-to-action, a full
 * grounded turn (user bubble → tool chip → cited answer), the model picker,
 * markdown rendering while streaming, abort-on-unmount, the header's
 * conversation controls (instructions, history, New chat), and photo
 * attachments (drop → preview → image-only send).
 */

const streamChat = vi.hoisted(() =>
  vi.fn<(options: StreamChatOptions) => AsyncGenerator<ChatStreamEvent>>(),
)
const aiApiKeyForConfig = vi.hoisted(() =>
  vi.fn<(config: AiProviderConfig) => Promise<string | null>>(),
)
const resolveWikiTarget = vi.hoisted(() =>
  vi.fn<
    (
      target: string,
    ) => Promise<{ kind: 'resolved'; ref: string } | { kind: 'unresolved'; text: string }>
  >(),
)
const loadChatGraphContext = vi.hoisted(() =>
  vi.fn<(graphName: string, deps?: GraphContextDeps) => Promise<CloudSafe<CloudGraphContext>>>(),
)
const searchNotes = vi.hoisted(() =>
  vi.fn<(query: string, limit?: number) => Promise<{ path: string; title: string }[]>>(),
)
const listPrivateNotePaths = vi.hoisted(() => vi.fn<() => Promise<string[]>>())
const listAgentProfiles = vi.hoisted(() =>
  vi.fn<() => Promise<import('@kore/core').AgentProfile[]>>(),
)
const resolveNoteMentions = vi.hoisted(() =>
  vi.fn<(text: string) => Promise<import('@kore/core').ResolvedNoteMention[]>>(),
)
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  streamChat,
  aiApiKeyForConfig,
  resolveWikiTarget,
  loadChatGraphContext,
  searchNotes,
  listPrivateNotePaths,
  listAgentProfiles,
  resolveNoteMentions,
}))
const settingsState = vi.hoisted(() => ({
  models: [] as AiProviderConfig[],
  defaultId: null as string | null,
  selection: null as ChatModelSelection | null,
  activeAgent: null as string | null,
}))
const updatedSettings: Partial<Settings>[] = []

// Stateful like the real provider: a chatModelSelection patch re-renders with
// the new value, so picking a model in the UI applies instantly here too.
vi.mock('@/providers/settings-provider', async () => {
  const { useState } = await import('react')
  return {
    useSettings: () => {
      const [selection, setSelection] = useState(settingsState.selection)
      return {
        settings: {
          aiProviders: settingsState.models,
          defaultAiProviderId: settingsState.defaultId,
          chatModelSelection: selection,
          chatSystemPrompt: '',
          activeAgentProfile: settingsState.activeAgent,
          mcpServers: [],
          ownMcpVaults: [],
        },
        updateSettings: (patch: Partial<Settings>) => {
          updatedSettings.push(patch)
          if (patch.chatModelSelection !== undefined) {
            setSelection(patch.chatModelSelection)
          }
        },
      }
    },
  }
})

// No open index → the provider's persistence layer stays inert; these tests
// cover the screen, chat-provider.test.tsx covers persistence.
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ indexGeneration: null, graph: null }),
}))

// jsdom can't host the ProseMirror contenteditable (same stub as the palette
// tests); markdown rendering is the editor's concern, not this screen's.
vi.mock('@/editor/markdown-preview', () => ({
  MarkdownPreview: ({
    content,
    onWikiLinkClick,
  }: {
    content: string
    onWikiLinkClick?: (options: { target: string; openInSplit: boolean }) => void
  }) => {
    const wikiTargets = Array.from(
      content.matchAll(/\[\[([^\]|]+)(?:\|[^\]]*)?\]\]/g),
      (match) => match[1]!,
    )
    return (
      <div data-testid="markdown-preview">
        {content}
        {wikiTargets.map((target) => (
          <button
            key={target}
            type="button"
            onClick={(event) => onWikiLinkClick?.({ target, openInSplit: isModEvent(event) })}
          >
            Open {target}
          </button>
        ))}
      </div>
    )
  },
}))
vi.mock('@/lib/provider-fetch', () => ({ providerFetch: vi.fn() }))
const applyTagIcon = vi.hoisted(() => vi.fn(() => Promise.resolve()))
vi.mock('@/hooks/use-apply-tag-icon', () => ({ useApplyTagIcon: () => applyTagIcon }))

const GRAPH: GraphInfo = { root: '/graphs/test', name: 'test-graph', generation: 1 }

const GRAPH_CONTEXT = cloudSafeGraphContext({
  graphName: 'test-graph',
  noteCount: 3,
  dailyNoteCount: 1,
  earliestDailyDate: '2026-06-01',
  latestDailyDate: '2026-06-01',
  tags: [{ tag: 'book', count: 2 }],
  tagsTruncated: false,
})

beforeEach(() => {
  settingsState.models = []
  settingsState.defaultId = null
  settingsState.selection = null
  settingsState.activeAgent = null
  updatedSettings.length = 0
  listAgentProfiles.mockReset().mockResolvedValue([])
  streamChat.mockReset()
  aiApiKeyForConfig.mockReset().mockResolvedValue('sk-test')
  loadChatGraphContext.mockReset().mockResolvedValue(GRAPH_CONTEXT)
  resolveWikiTarget.mockReset().mockImplementation(async (target) => ({
    kind: 'resolved',
    ref: `notes/${target.toLowerCase()}.md`,
  }))
  searchNotes.mockReset().mockResolvedValue([])
  listPrivateNotePaths.mockReset().mockResolvedValue([])
  resolveNoteMentions.mockReset().mockResolvedValue([])
})

const MODEL: AiProviderConfig = { id: 'm1', provider: 'openai', model: 'gpt-5.1', keyHint: '12345' }

function configureModel() {
  settingsState.models = [MODEL]
  settingsState.defaultId = 'm1'
}

function scriptTurn(events: ChatStreamEvent[]) {
  streamChat.mockImplementation(function script() {
    return (async function* () {
      yield* events
    })()
  })
}

/** A tiny PNG-magic-bytes file — base64 `iVBORw==` once read. */
function pngFile(name: string): File {
  return new File([new Uint8Array([0x89, 0x50, 0x4e, 0x47])], name, { type: 'image/png' })
}

/** Dispatches a real drop with the files loaded into a real `DataTransfer`. */
function dropFiles(target: Element, files: File[]): boolean {
  const dataTransfer = new DataTransfer()
  for (const file of files) {
    dataTransfer.items.add(file)
  }
  return target.dispatchEvent(
    new DragEvent('drop', { dataTransfer, bubbles: true, cancelable: true }),
  )
}

let probedSend: ((text: string) => Promise<void>) | null = null
let probedNewChat: (() => void) | null = null
let probedRoute: unknown = null

function SendProbe(): ReactElement | null {
  const session = useChatSession()
  probedSend = session.send
  probedNewChat = session.newChat
  return null
}

function RouteProbe(): ReactElement | null {
  probedRoute = useRouter().route
  return null
}

function renderChat() {
  probedSend = null
  probedRoute = null
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(
    <QueryClientProvider client={client}>
      <RouterProvider>
        <TooltipProvider>
          <ChatProvider graph={GRAPH}>
            {/* The composer floats over the turn list anchored to the screen's
                bottom edge, so the screen needs the bounded height the app
                shell provides in production. */}
            <div style={{ height: 480 }}>
              <ChatScreen />
            </div>
            <SendProbe />
            <RouteProbe />
          </ChatProvider>
        </TooltipProvider>
      </RouterProvider>
    </QueryClientProvider>,
  )
}

/** Unfold a settled turn's tool activity, where its chips live once it is done. */
async function openActivity(view: { getByRole: typeof page.getByRole }): Promise<void> {
  const fold = view.getByRole('button', { name: /^Worked ·/ }).first()
  await expect.element(fold).toBeVisible()
  if (fold.element().getAttribute('aria-expanded') === 'false') {
    await fold.click()
  }
}

describe('ChatScreen', () => {
  it('shows the add-a-provider call to action when nothing is configured', async () => {
    const view = await renderChat()
    await expect
      .element(view.getByRole('button', { name: /add an ai provider/i }))
      .toBeInTheDocument()
    expect(view.getByLabelText('Chat message').query()).toBeNull()
  })

  it('names the active agent by its soul title and follows a renamed folder', async () => {
    configureModel()
    settingsState.activeAgent = 'test-agent'
    listAgentProfiles.mockResolvedValue([
      {
        slug: 'Knowledge Manager',
        name: 'Knowledge Manager',
        aliases: ['Test Agent'],
        provider: null,
        model: null,
        soulPath: 'agents/Knowledge Manager/soul.md',
        memoryPath: 'agents/Knowledge Manager/memory.md',
      },
    ])
    const view = await renderChat()
    await expect
      .element(view.getByRole('button', { name: 'Active agent' }))
      .toHaveTextContent('Knowledge Manager')
    await expect
      .poll(() => updatedSettings)
      .toContainEqual({ activeAgentProfile: 'Knowledge Manager' })
  })

  it('keeps the conversation controls in the header, out of the composer', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'sure' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'sure' }] },
    ])
    const view = await renderChat()

    // Before a first message: instructions and the "New chat" name, nothing
    // to leave yet. (The conversation menu is index-gated and stays out of
    // this harness, which runs with no open index.)
    const header = page.getByRole('banner')
    await expect.element(header.getByRole('button', { name: 'Chat instructions' })).toBeVisible()
    await expect.element(header.getByText('New chat')).toBeVisible()
    expect(header.getByRole('button', { name: 'New chat' }).query()).toBeNull()
    expect(header.getByRole('button', { name: 'Chat menu' }).query()).toBeNull()

    await probedSend?.('hello')

    await expect.element(header.getByRole('button', { name: 'New chat' })).toBeVisible()
    // The conversation takes its first message as its name.
    await expect.element(header.getByText('hello')).toBeVisible()
    // The composer keeps only what is about the message being written.
    const composer = view.getByLabelText('Chat message').element().closest('div')
    expect(composer?.querySelector('[aria-label="New chat"]')).toBeNull()
    expect(composer?.querySelector('[aria-label="Chat menu"]')).toBeNull()
  })

  it('edits both instruction layers from the chat, not only from Settings', async () => {
    configureModel()
    const view = await renderChat()

    await userEvent.click(view.getByRole('button', { name: 'Chat instructions' }))
    const always = view.getByLabelText('Always-on instructions')
    await expect.element(always).toBeVisible()
    await userEvent.fill(always, 'Reply in Italian.')
    await userEvent.fill(view.getByLabelText('Conversation instructions'), 'Bullet points only.')
    // Blur commits the persisted half; the per-conversation half is session state.
    await userEvent.click(view.getByLabelText('Chat message'))

    expect(updatedSettings.at(-1)).toEqual({ chatSystemPrompt: 'Reply in Italian.' })
  })

  it('runs a grounded turn: user bubble, search chip, cited answer', async () => {
    configureModel()
    scriptTurn([
      { type: 'tool-call', call: { tool: 'search', toolCallId: 'tool-1', query: 'atlas' } },
      {
        type: 'tool-result',
        result: {
          tool: 'search',
          toolCallId: 'tool-1',
          query: 'atlas',
          hits: [{ path: 'notes/atlas.md', title: 'Atlas' }],
        },
      },
      { type: 'text-delta', text: 'It ships in June. [[Atlas]]' },
      {
        type: 'complete',
        messages: [{ role: 'assistant', content: 'It ships in June. [[Atlas]]' }],
      },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'when does atlas ship?{Enter}')
    await openActivity(view)

    // The header's title repeats the first message; the bubble is last.
    await expect.element(view.getByText('when does atlas ship?').last()).toBeInTheDocument()
    await expect.element(view.getByText(/Searched “atlas” · 1 note/)).toBeInTheDocument()
    // The turn settled, so the answer renders as markdown (not plain text).
    await expect
      .element(view.getByTestId('markdown-preview'))
      .toHaveTextContent('It ships in June.')
    await view.getByRole('button', { name: 'Atlas', exact: true }).click()
    expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' })

    // The turn went out with the keychain key and the full derived history.
    expect(aiApiKeyForConfig).toHaveBeenCalledWith(MODEL)
    const options = streamChat.mock.lastCall?.[0]
    expect(options?.config).toEqual(MODEL)
    expect(options?.messages.at(-1)).toEqual({ role: 'user', content: 'when does atlas ship?' })
  })

  it('sets a tag icon by itself once the turn settles, one Undo away', async () => {
    configureModel()
    scriptTurn([
      { type: 'tool-call', call: { tool: 'tags', toolCallId: 'tool-1' } },
      { type: 'tool-result', result: { tool: 'tags', toolCallId: 'tool-1', count: 7 } },
      { type: 'tool-call', call: { tool: 'tagIcons', toolCallId: 'tool-2' } },
      { type: 'tool-result', result: { tool: 'tagIcons', toolCallId: 'tool-2', count: 217 } },
      { type: 'tool-call', call: { tool: 'setTagIcon', toolCallId: 'tool-3', tag: 'company' } },
      {
        type: 'tool-result',
        result: {
          tool: 'setTagIcon',
          toolCallId: 'tool-3',
          tag: 'company',
          path: 'tags/company.md',
          icon: 'icon:buildings',
          previousIcon: null,
          error: null,
          decision: 'pending',
        },
      },
      { type: 'text-delta', text: 'Gave #company the buildings symbol.' },
      {
        type: 'complete',
        messages: [{ role: 'assistant', content: 'Gave #company the buildings symbol.' }],
      },
    ])
    const view = await renderChat()

    await userEvent.type(
      view.getByLabelText('Chat message'),
      'give #company a building icon{Enter}',
    )
    await openActivity(view)

    await expect.element(view.getByText(/Listed the types · 7 types/)).toBeInTheDocument()
    await expect
      .element(view.getByText(/Looked up the app’s icons · 217 icons/))
      .toBeInTheDocument()
    const card = view.getByRole('group', { name: 'Changed the icon of Company' })
    await expect.element(card).toBeVisible()
    await expect.element(card.getByText('buildings')).toBeVisible()
    await expect.element(card.getByRole('button', { name: 'Undo' })).toBeVisible()
    expect(applyTagIcon).toHaveBeenCalledOnce()
    expect(applyTagIcon).toHaveBeenCalledWith({
      tag: 'company',
      icon: 'icon:buildings',
      previousIcon: null,
    })
  })

  it('copies a settled reply as the markdown the model wrote', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'It ships in June. [[Atlas]]' },
      {
        type: 'complete',
        messages: [{ role: 'assistant', content: 'It ships in June. [[Atlas]]' }],
      },
    ])
    const writeText = vi.fn(async () => {})
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true })
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'when does atlas ship?{Enter}')
    const copyButton = view.getByRole('button', { name: 'Copy reply' })
    const copyFooter = copyButton.element().closest('[data-slot="message-footer"]')
    if (!(copyFooter instanceof HTMLElement)) {
      expect.unreachable('copy button did not render in a message footer')
    }

    // The footer is hover-revealed on fine pointers only: this browser suite
    // emulates touch (`hasTouch`), where a hover affordance is unreachable,
    // so the coarse-pointer rule keeps the actions visible from the start.
    expect(getComputedStyle(copyFooter).opacity).toBe('1')
    expect(getComputedStyle(copyFooter).pointerEvents).toBe('auto')
    expect(getComputedStyle(copyButton.element()).width).toBe('20px')
    expect(copyFooter.parentElement?.classList.contains('group/assistant-response')).toBe(true)
    expect(copyFooter.classList.contains('group-hover/assistant-response:opacity-100')).toBe(true)
    expect(copyFooter.classList.contains('pointer-coarse:opacity-100')).toBe(true)
    await copyButton.click()

    // The wiki link survives the copy, so a pasted reply still links.
    expect(writeText).toHaveBeenCalledWith('It ships in June. [[Atlas]]')
  })

  it('navigates ⌘-clicked tool-result and read-note links in place (no panes mounted)', async () => {
    configureModel()
    scriptTurn([
      { type: 'tool-call', call: { tool: 'search', toolCallId: 'tool-1', query: 'atlas' } },
      {
        type: 'tool-result',
        result: {
          tool: 'search',
          toolCallId: 'tool-1',
          query: 'atlas',
          hits: [{ path: 'notes/atlas.md', title: 'Atlas' }],
        },
      },
      {
        type: 'tool-call',
        call: { tool: 'read', toolCallId: 'tool-2', paths: ['notes/brief.md'] },
      },
      {
        type: 'tool-result',
        result: {
          tool: 'read',
          toolCallId: 'tool-2',
          notes: [{ path: 'notes/brief.md', title: 'Brief', error: null }],
        },
      },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Done.' }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'open the source notes{Enter}')
    await openActivity(view)
    await view
      .getByRole('button', { name: 'Atlas', exact: true })
      .click({ modifiers: ['ControlOrMeta'] })

    await vi.waitFor(() => expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' }))

    await view
      .getByRole('button', { name: 'Brief', exact: true })
      .click({ modifiers: ['ControlOrMeta'] })

    await vi.waitFor(() => expect(probedRoute).toEqual({ kind: 'note', path: 'notes/brief.md' }))
  })

  it('opens cited wiki links from settled chat markdown', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'See [[Atlas]] and #book.' },
      {
        type: 'complete',
        messages: [{ role: 'assistant', content: 'See [[Atlas]] and #book.' }],
      },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'what should I open?{Enter}')
    await view.getByRole('button', { name: 'Open Atlas' }).click()

    await vi.waitFor(() => expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' }))
  })

  it('navigates ⌘-clicked cited wiki links in place (no panes mounted)', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'See [[Atlas]].' },
      {
        type: 'complete',
        messages: [{ role: 'assistant', content: 'See [[Atlas]].' }],
      },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'what should I open?{Enter}')
    await view.getByRole('button', { name: 'Open Atlas' }).click({ modifiers: ['ControlOrMeta'] })

    await vi.waitFor(() => expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' }))
  })

  it('offers the provider catalog in the picker, keeping a custom model selectable', async () => {
    configureModel()
    const view = await renderChat()

    // Options render in a portal, so they're queried from the page.
    await view.getByRole('combobox', { name: 'Model' }).click()

    await expect.element(page.getByText('OpenAI')).toBeInTheDocument()
    await expect.element(page.getByRole('option', { name: 'GPT-5.6 Sol' })).toBeVisible()
    const labels = page
      .getByRole('option')
      .elements()
      .map((option) => option.textContent)
    // The full curated catalog plus the entry's custom configured model.
    expect(labels).toEqual([
      'GPT-6.2 Astra',
      'GPT-6.2 Sol',
      'GPT-6.1 Terra',
      'GPT-6 Luna',
      'GPT-5.6 Sol',
      'GPT-5.6 Terra',
      'GPT-5.6 Luna',
      'gpt-5.1',
    ])
  })

  it('routes the turn to the picked catalog model', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'Hi.' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Hi.' }] },
    ])
    const view = await renderChat()

    await view.getByRole('combobox', { name: 'Model' }).click()
    await page.getByRole('option', { name: 'GPT-5.6 Terra' }).click()

    await userEvent.type(view.getByLabelText('Chat message'), 'hi{Enter}')

    await vi.waitFor(() => expect(streamChat).toHaveBeenCalledTimes(1))
    // Same entry (id → keychain key), with the picked model applied.
    expect(streamChat.mock.lastCall?.[0].config).toEqual({ ...MODEL, model: 'gpt-5.6-terra' })
  })

  it('starts the picker on the model persisted from the last session', async () => {
    configureModel()
    settingsState.selection = { configId: 'm1', modelId: 'gpt-5.6-luna' }
    const view = await renderChat()

    await view.getByRole('combobox', { name: 'Model' }).click()

    const picked = page.getByRole('option', { name: 'GPT-5.6 Luna' })
    await expect.element(picked).toHaveAttribute('aria-selected', 'true')
  })

  it('starts note context from the composer add menu', async () => {
    configureModel()
    const view = await renderChat()

    await view.getByRole('button', { name: 'Add context' }).click()
    await expect.element(page.getByText('Upload files', { exact: true })).toBeVisible()
    await page.getByRole('menuitem', { name: /Mention a note/ }).click()

    await expect.element(view.getByLabelText('Chat message')).toHaveValue('@')
  })

  it('sends the graph overview context with each turn', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'Hi.' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Hi.' }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'hi{Enter}')

    await vi.waitFor(() => expect(streamChat).toHaveBeenCalledTimes(1))
    expect(loadChatGraphContext).toHaveBeenCalledWith('test-graph')
    expect(streamChat.mock.lastCall?.[0].context).toEqual(GRAPH_CONTEXT)
  })

  it('still sends the turn, without an overview, when the context load fails', async () => {
    configureModel()
    loadChatGraphContext.mockRejectedValue(new Error('index not open'))
    scriptTurn([
      { type: 'text-delta', text: 'Hi.' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Hi.' }] },
    ])
    const view = await renderChat()
    const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {})

    await userEvent.type(view.getByLabelText('Chat message'), 'hi{Enter}')

    await vi.waitFor(() => expect(streamChat).toHaveBeenCalledTimes(1))
    expect(streamChat.mock.lastCall?.[0].context).toBeNull()
    await expect.element(view.getByText('Hi.')).toBeInTheDocument()
    expect(consoleError).toHaveBeenCalledWith('chat graph context failed:', 'index not open')
    consoleError.mockRestore()
  })

  it('renders listing chips: recent notes by tag and a daily range', async () => {
    configureModel()
    scriptTurn([
      { type: 'tool-call', call: { tool: 'recents', toolCallId: 'tool-1', tag: 'book' } },
      {
        type: 'tool-result',
        result: {
          tool: 'recents',
          toolCallId: 'tool-1',
          tag: 'book',
          notes: [{ path: 'notes/atlas.md', title: 'Atlas' }],
          error: null,
        },
      },
      { type: 'tool-call', call: { tool: 'recents', toolCallId: 'tool-3', tag: '*' } },
      {
        type: 'tool-result',
        result: {
          tool: 'recents',
          toolCallId: 'tool-3',
          tag: '*',
          notes: [],
          error: 'Not a type — leave it out to list all recent notes.',
        },
      },
      {
        type: 'tool-call',
        call: { tool: 'dailies', toolCallId: 'tool-2', start: '2026-06-01', end: '2026-06-11' },
      },
      {
        type: 'tool-result',
        result: {
          tool: 'dailies',
          toolCallId: 'tool-2',
          start: '2026-06-01',
          end: '2026-06-11',
          days: [
            { path: 'daily/2026-06-10.md', title: '2026-06-10' },
            { path: 'daily/2026-06-09.md', title: '2026-06-09' },
          ],
        },
      },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Done.' }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'what have I been reading?{Enter}')
    await openActivity(view)

    await view.getByRole('button', { name: '#book' }).click()
    expect(probedRoute).toEqual({ kind: 'allNotes', filter: { kind: 'tag', tag: 'book' } })
    await view.getByRole('button', { name: 'Atlas', exact: true }).click()
    expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' })
    // A refused listing shows the refusal, not a misleading count.
    await expect.element(view.getByText(/Listed #\* notes — Not a type/)).toBeInTheDocument()
    await expect
      .element(view.getByText(/Listed daily notes 2026-06-01 – 2026-06-11 · 2 days/))
      .toBeInTheDocument()
    await view.getByRole('button', { name: '2026-06-10' }).click()
    expect(probedRoute).toEqual({ kind: 'daily', date: '2026-06-10' })
  })

  it('renders an attachment chip: filenames, with per-asset refusals inline', async () => {
    configureModel()
    scriptTurn([
      {
        type: 'tool-call',
        call: {
          tool: 'assets',
          toolCallId: 'tool-1',
          paths: ['assets/chart.png', 'assets/scan.pdf'],
        },
      },
      {
        type: 'tool-result',
        result: {
          tool: 'assets',
          toolCallId: 'tool-1',
          assets: [
            { path: 'assets/chart.png', error: null },
            { path: 'assets/scan.pdf', error: 'This asset cannot be read by AI.' },
          ],
        },
      },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Done.' }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'what does the chart show?{Enter}')
    await openActivity(view)

    // Entries are labeled by filename; a refused asset keeps its refusal inline.
    await expect.element(view.getByText('chart.png')).toBeInTheDocument()
    await expect
      .element(view.getByText(/scan\.pdf — This asset cannot be read by AI\./))
      .toBeInTheDocument()
  })

  it('renders markdown while the reply is still streaming', async () => {
    configureModel()
    streamChat.mockImplementation(() =>
      (async function* (): AsyncGenerator<ChatStreamEvent> {
        yield { type: 'text-delta', text: 'Streaming **markdown**' }
        await new Promise<never>(() => {})
      })(),
    )
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'hi{Enter}')

    await expect
      .element(view.getByTestId('markdown-preview'))
      .toHaveTextContent('Streaming **markdown**')
    // Nothing to copy until the reply is whole.
    expect(view.getByRole('button', { name: 'Copy reply' }).query()).toBeNull()
  })

  it('queues a second send fired mid-stream and delivers it after the first', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'One.' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'One.' }] },
    ])
    const view = await renderChat()
    if (!probedSend) {
      expect.unreachable('probe did not capture send')
    }
    const send = probedSend

    // Two sends in one tick — rendered state (and refs synced to it) still
    // says idle for both, so the busy check must be synchronous: the second
    // message queues (never streams concurrently) and rides once the first
    // turn settles.
    await Promise.all([send('one'), send('two')])

    await vi.waitFor(() => expect(streamChat).toHaveBeenCalledTimes(2))
    // Exact match: the assistant's reply ("One.") also contains this text.
    // The header's title repeats the first message; the bubble is last.
    await expect.element(view.getByText('one', { exact: true }).last()).toBeInTheDocument()
    await expect.element(view.getByText('two', { exact: true })).toBeInTheDocument()
  })

  it('keeps the waiting indicator when Enter steers before any answer arrives', async () => {
    configureModel()
    const steers: string[] = []
    streamChat.mockImplementation((options) => {
      const steered = new Promise<ChatStreamEvent>((resolve) => {
        options.steering?.onSteerReady(async (text) => {
          steers.push(text)
          resolve({ type: 'steer', text })
        })
      })
      return (async function* (): AsyncGenerator<ChatStreamEvent> {
        yield await steered
        await new Promise<never>(() => {})
      })()
    })
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'first{Enter}')
    await expect.element(view.getByText('Thinking')).toBeInTheDocument()
    await userEvent.type(view.getByLabelText('Chat message'), 'second')
    // The composer promises what Enter will do before it is pressed.
    await expect
      .element(
        view.getByText('Steering — Enter sends to the current reply · ⌘↩ queues it for after'),
      )
      .toBeInTheDocument()
    await userEvent.keyboard('{Enter}')

    // Delivered into the live turn — no card, no second run, composer clear.
    await vi.waitFor(() => expect(steers).toEqual(['second']))
    expect(streamChat).toHaveBeenCalledTimes(1)
    expect(view.getByText(/Queued —/).query()).toBeNull()
    await expect.element(view.getByLabelText('Chat message')).toHaveValue('')
    await expect.element(view.getByText('second', { exact: true })).toBeInTheDocument()
    await expect.element(view.getByText('Thinking')).toBeInTheDocument()
  })

  it('⌘-Enter mid-stream parks the message as a queued card, discarded on demand', async () => {
    configureModel()
    streamChat.mockImplementation(() =>
      (async function* (): AsyncGenerator<ChatStreamEvent> {
        yield { type: 'text-delta', text: 'Thinking…' }
        // Never settles — the queue stays parked for the whole test.
        await new Promise<never>(() => {})
      })(),
    )
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'first{Enter}')
    await expect.element(view.getByText('Thinking')).toBeInTheDocument()
    await userEvent.type(view.getByLabelText('Chat message'), 'second')
    await userEvent.keyboard(
      /Mac|iPhone|iPad/.test(navigator.platform)
        ? '{Meta>}{Enter}{/Meta}'
        : '{Control>}{Enter}{/Control}',
    )

    await expect
      .element(view.getByText('Queued — sends when the reply finishes'))
      .toBeInTheDocument()
    await expect.element(view.getByText('second', { exact: true })).toBeInTheDocument()
    // Sending by hand needs the stream to settle first.
    await expect
      .element(view.getByRole('button', { name: 'Send queued message: second' }))
      .toBeDisabled()

    await view.getByRole('button', { name: 'Discard queued message: second' }).click()
    expect(view.getByText('Queued — sends when the reply finishes').query()).toBeNull()
    expect(streamChat).toHaveBeenCalledTimes(1)
  })

  it('surfaces a missing keychain entry as an in-transcript error', async () => {
    configureModel()
    aiApiKeyForConfig.mockResolvedValueOnce(null)
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'hi{Enter}')
    await expect.element(view.getByText(/No API key found for this provider/)).toBeInTheDocument()
    expect(streamChat).not.toHaveBeenCalled()
  })

  it('aborts an in-flight turn when the provider unmounts (graph switch)', async () => {
    configureModel()
    let signal: AbortSignal | undefined
    streamChat.mockImplementation((options) => {
      signal = options.signal
      return (async function* (): AsyncGenerator<ChatStreamEvent> {
        yield { type: 'text-delta', text: 'Hi' }
        // Never settles — the turn only ends through the abort signal.
        await new Promise<never>(() => {})
      })()
    })
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'hey{Enter}')
    await vi.waitFor(() => expect(signal).toBeDefined())
    expect(signal?.aborted).toBe(false)

    // Switching graphs remounts the workspace tree: the dead conversation
    // must not keep reading whichever graph is open now.
    await view.unmount()
    expect(signal?.aborted).toBe(true)
  })

  it('sends a dropped photo with no text as an image-only message', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'A cat.' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'A cat.' }] },
    ])
    const view = await renderChat()

    // Dropped on the textarea, handled by the screen-level drop target.
    dropFiles(view.getByLabelText('Chat message').element(), [pngFile('cat.png')])
    await expect.element(view.getByRole('button', { name: 'Remove cat.png' })).toBeInTheDocument()

    await userEvent.type(view.getByLabelText('Chat message'), '{Enter}')

    await vi.waitFor(() => expect(streamChat).toHaveBeenCalled())
    expect(streamChat.mock.lastCall?.[0]?.messages.at(-1)).toEqual({
      role: 'user',
      content: [
        {
          type: 'file',
          data: 'data:image/png;base64,iVBORw==',
          mediaType: 'image/png',
          filename: 'cat.png',
        },
      ],
    })
    // The queue cleared; the photo now lives in the transcript bubble.
    expect(view.getByRole('button', { name: 'Remove cat.png' }).query()).toBeNull()
    await expect.element(view.getByAltText('cat.png')).toBeInTheDocument()
  })

  it('a drop still reading when New chat clears the session never lands', async () => {
    configureModel()
    const view = await renderChat()

    // A file whose read only settles when the test says so.
    let releaseRead: (buffer: ArrayBuffer) => void = () => {}
    const file = pngFile('cat.png')
    Object.defineProperty(file, 'arrayBuffer', {
      value: () =>
        new Promise<ArrayBuffer>((resolve) => {
          releaseRead = resolve
        }),
    })
    dropFiles(view.getByLabelText('Chat message').element(), [file])

    probedNewChat?.()
    releaseRead(new Uint8Array([0x89]).buffer)
    await new Promise((resolve) => setTimeout(resolve, 100))

    expect(view.getByAltText('cat.png').query()).toBeNull()
  })

  it('claims non-image file drops so the webview never navigates to them', async () => {
    configureModel()
    const view = await renderChat()

    const notCancelled = dropFiles(view.getByLabelText('Chat message').element(), [
      new File(['hi'], 'notes.txt', { type: 'text/plain' }),
    ])

    // dispatchEvent returns false when a handler called preventDefault.
    expect(notCancelled).toBe(false)
    expect(view.getByAltText('notes.txt').query()).toBeNull()
  })

  it('a removed attachment never sends', async () => {
    configureModel()
    const view = await renderChat()

    dropFiles(view.getByLabelText('Chat message').element(), [pngFile('cat.png')])
    await view.getByRole('button', { name: 'Remove cat.png' }).click()
    expect(view.getByAltText('cat.png').query()).toBeNull()

    // Nothing left to send: Enter on the empty composer is a no-op again.
    await userEvent.type(view.getByLabelText('Chat message'), '{Enter}')
    expect(streamChat).not.toHaveBeenCalled()
  })

  it('has no chat mode selector: the assistant can always change notes', async () => {
    configureModel()
    const view = await renderChat()
    await expect.element(view.getByLabelText('Chat message')).toBeVisible()
    expect(view.getByRole('combobox', { name: 'Chat mode' }).query()).toBeNull()
  })

  it('promotes a ::note directive to a card that opens the note', async () => {
    configureModel()
    const reply = 'The plan lives here:\n::note{path="notes/atlas.md"}'
    scriptTurn([
      { type: 'text-delta', text: reply },
      { type: 'complete', messages: [{ role: 'assistant', content: reply }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'where is the plan?{Enter}')

    // The directive line became a card; the prose kept rendering as markdown.
    await expect
      .element(view.getByTestId('markdown-preview'))
      .toHaveTextContent('The plan lives here:')
    const card = view.getByRole('button', { name: 'Open note atlas' })
    await expect.element(card).toBeInTheDocument()
    await card.click()
    expect(probedRoute).toEqual({ kind: 'note', path: 'notes/atlas.md' })
  })

  it('suggests notes on @, private excluded, and sends the resolved mention', async () => {
    configureModel()
    searchNotes.mockResolvedValue([
      { path: 'notes/atlas.md', title: 'Atlas' },
      { path: 'notes/diary.md', title: 'Diary' },
    ])
    listPrivateNotePaths.mockResolvedValue(['notes/diary.md'])
    resolveNoteMentions.mockResolvedValue([
      {
        target: 'Atlas',
        path: 'notes/atlas.md',
        title: 'Atlas',
        content: 'Ships in June.',
        error: null,
      },
    ])
    scriptTurn([{ type: 'complete', messages: [{ role: 'assistant', content: 'It ships.' }] }])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'tell me about @atl')

    // The private note never shows up as a suggestion.
    const option = view.getByRole('option', { name: /Atlas/ })
    await expect.element(option).toBeInTheDocument()
    expect(view.getByRole('option', { name: /Diary/ }).query()).toBeNull()

    await option.click()
    await expect
      .element(view.getByLabelText('Chat message'))
      .toHaveValue('tell me about [[Atlas]] ')

    await userEvent.type(view.getByLabelText('Chat message'), '{Enter}')
    await vi.waitFor(() => expect(streamChat).toHaveBeenCalledTimes(1))

    // The model message carries the note's content; the bubble stays as typed.
    const content = streamChat.mock.lastCall?.[0]?.messages.at(-1)?.content
    expect(content).toContain('tell me about [[Atlas]]')
    expect(content).toContain('<mentioned-note path="notes/atlas.md" title="Atlas">')
    expect(content).toContain('Ships in June.')
    await view.getByRole('button', { name: 'Used 1 note' }).click()
    await expect
      .element(view.getByRole('button', { name: /Open note Atlas/ }))
      .toHaveAttribute('title', expect.stringContaining('Ships in June.'))
    // The header's title repeats the first message; the bubble is last.
    await expect.element(view.getByText('tell me about [[Atlas]]').last()).toBeInTheDocument()
  })

  it('New chat clears the conversation', async () => {
    configureModel()
    scriptTurn([
      { type: 'text-delta', text: 'Hello!' },
      { type: 'complete', messages: [{ role: 'assistant', content: 'Hello!' }] },
    ])
    const view = await renderChat()

    await userEvent.type(view.getByLabelText('Chat message'), 'hey{Enter}')
    await expect.element(view.getByTestId('markdown-preview')).toHaveTextContent('Hello!')

    await view.getByRole('button', { name: /new chat/i }).click()
    expect(view.getByTestId('markdown-preview').query()).toBeNull()
    expect(view.getByText('hey').query()).toBeNull()
  })
})
