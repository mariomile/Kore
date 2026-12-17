import { describe, expect, it } from 'vitest'
import type { ChatStreamEvent } from './stream-chat'
import {
  conversationContextNotes,
  appendEvent,
  buildHistory,
  NO_REPLY_NOTICE,
  settleNoteEdit,
  STEER_INTERRUPTED,
  userMessage,
  type AssistantPart,
  type ChatAttachment,
  type ChatTurn,
} from './transcript'

function fold(events: ChatStreamEvent[]): AssistantPart[] {
  return events.reduce<AssistantPart[]>(appendEvent, [])
}

describe('appendEvent', () => {
  it('grows one thinking block until the model moves on, then records how long it ran', () => {
    expect(
      fold([
        { type: 'reasoning-delta', text: '' },
        { type: 'reasoning-delta', text: '**Reading notes**' },
        { type: 'reasoning-delta', text: ' and more' },
        { type: 'reasoning-end', durationMs: 4200 },
        { type: 'text-delta', text: 'Answer' },
      ]),
    ).toEqual([
      { kind: 'thinking', text: '**Reading notes** and more', durationMs: 4200 },
      { kind: 'text', text: 'Answer' },
    ])
  })

  it('starts a new thinking block after a settled one, and settles one left open by a stop', () => {
    const parts = fold([
      { type: 'reasoning-delta', text: 'first' },
      { type: 'reasoning-end', durationMs: 1000 },
      { type: 'reasoning-delta', text: 'second' },
      { type: 'aborted', messages: [] },
    ])
    expect(parts.slice(0, 2)).toEqual([
      { kind: 'thinking', text: 'first', durationMs: 1000 },
      { kind: 'thinking', text: 'second', durationMs: 0 },
    ])
  })

  it('does not count thinking as a reply', () => {
    const parts = fold([
      { type: 'reasoning-delta', text: 'hmm' },
      { type: 'reasoning-end', durationMs: 10 },
      { type: 'complete', messages: [] },
    ])
    expect(parts.at(-1)).toEqual({ kind: 'notice', tone: 'info', text: NO_REPLY_NOTICE })
  })

  it('merges consecutive text deltas into one part', () => {
    expect(
      fold([
        { type: 'text-delta', text: 'Hello ' },
        { type: 'text-delta', text: 'world' },
      ]),
    ).toEqual([{ kind: 'text', text: 'Hello world' }])
  })

  it('places a steer where the reply split and settles a tool it cut short', () => {
    const parts = fold([
      { type: 'text-delta', text: 'Looking… ' },
      { type: 'tool-call', call: { tool: 'search', toolCallId: 'tool-1', query: 'coast' } },
      { type: 'steer', text: 'actually, mountains' },
      { type: 'text-delta', text: 'Mountains, then.' },
    ])
    expect(parts).toEqual([
      { kind: 'text', text: 'Looking… ' },
      {
        kind: 'tool',
        call: { tool: 'search', toolCallId: 'tool-1', query: 'coast' },
        result: null,
        error: STEER_INTERRUPTED,
      },
      { kind: 'steer', text: 'actually, mountains' },
      { kind: 'text', text: 'Mountains, then.' },
    ])
  })

  it('keeps text around tool activity as separate parts', () => {
    const parts = fold([
      { type: 'text-delta', text: 'Looking… ' },
      { type: 'tool-call', call: { tool: 'search', toolCallId: 'tool-1', query: 'atlas' } },
      {
        type: 'tool-result',
        result: {
          tool: 'search',
          toolCallId: 'tool-1',
          query: 'atlas',
          hits: [{ path: 'notes/a.md', title: 'Atlas' }],
        },
      },
      { type: 'text-delta', text: 'Found it.' },
    ])
    expect(parts).toEqual([
      { kind: 'text', text: 'Looking… ' },
      {
        kind: 'tool',
        call: { tool: 'search', toolCallId: 'tool-1', query: 'atlas' },
        result: {
          tool: 'search',
          toolCallId: 'tool-1',
          query: 'atlas',
          hits: [{ path: 'notes/a.md', title: 'Atlas' }],
        },
        error: null,
      },
      { kind: 'text', text: 'Found it.' },
    ])
  })

  it('tracks a read from pending call to settled result', () => {
    const pending = fold([
      { type: 'tool-call', call: { tool: 'read', toolCallId: 'tool-2', paths: ['notes/a.md'] } },
    ])
    expect(pending).toEqual([
      {
        kind: 'tool',
        call: { tool: 'read', toolCallId: 'tool-2', paths: ['notes/a.md'] },
        result: null,
        error: null,
      },
    ])

    const settled = appendEvent(pending, {
      type: 'tool-result',
      result: {
        tool: 'read',
        toolCallId: 'tool-2',
        notes: [{ path: 'notes/a.md', title: 'Atlas', error: null }],
      },
    })
    expect(settled[0]).toMatchObject({
      kind: 'tool',
      result: { tool: 'read', notes: [{ path: 'notes/a.md', title: 'Atlas', error: null }] },
    })
  })

  it('a tool error settles the in-flight call quietly, with no red notice', () => {
    const parts = fold([
      { type: 'tool-call', call: { tool: 'read', toolCallId: 'tool-4', paths: ['notes/a.md'] } },
      { type: 'tool-error', toolCallId: 'tool-4', message: 'file unreadable' },
    ])
    expect(parts).toEqual([
      {
        kind: 'tool',
        call: { tool: 'read', toolCallId: 'tool-4', paths: ['notes/a.md'] },
        result: null,
        error: 'file unreadable',
      },
    ])
  })

  it('a call that failed before it ran becomes one failed chip', () => {
    const parts = fold([
      {
        type: 'tool-error',
        toolCallId: 'tool-5',
        toolName: 'list_collection',
        message: 'Invalid input for list_collection: limit: Too big',
      },
    ])
    expect(parts).toEqual([
      {
        kind: 'tool',
        call: { tool: 'failed', toolCallId: 'tool-5', name: 'list_collection' },
        result: null,
        error: 'Invalid input for list_collection: limit: Too big',
      },
    ])
  })

  it('abort and error become notices; complete changes nothing', () => {
    const aborted = fold([
      { type: 'text-delta', text: 'Half…' },
      { type: 'aborted', messages: [] },
    ])
    expect(aborted.at(-1)).toEqual({ kind: 'notice', tone: 'info', text: 'Stopped.' })

    const errored = fold([{ type: 'error', message: 'auth failed', messages: [] }])
    expect(errored).toEqual([{ kind: 'notice', tone: 'error', text: 'auth failed' }])

    expect(appendEvent(errored, { type: 'complete', messages: [] })).toEqual(errored)
  })

  it('a turn that completes with only tool activity gets a reply notice', () => {
    // The step-ceiling dead end: tools ran, the model never synthesized, and
    // the turn settles. The user must see a notice, not silent tool chips.
    const parts = fold([
      { type: 'tool-call', call: { tool: 'read', toolCallId: 'tool-7', paths: ['notes/a.md'] } },
      {
        type: 'tool-result',
        result: {
          tool: 'read',
          toolCallId: 'tool-7',
          notes: [{ path: 'notes/a.md', title: 'Atlas', error: null }],
        },
      },
      { type: 'complete', messages: [] },
    ])
    expect(parts.at(-1)).toEqual({ kind: 'notice', tone: 'info', text: NO_REPLY_NOTICE })
  })

  it('complete adds no notice once the turn has answered', () => {
    const parts = fold([
      { type: 'text-delta', text: 'Here it is.' },
      { type: 'complete', messages: [] },
    ])
    expect(parts).toEqual([{ kind: 'text', text: 'Here it is.' }])
  })

  it('a terminal event settles tool calls still in flight — no eternal spinners', () => {
    const aborted = fold([
      { type: 'tool-call', call: { tool: 'read', toolCallId: 'tool-5', paths: ['notes/a.md'] } },
      { type: 'aborted', messages: [] },
    ])
    expect(aborted[0]).toMatchObject({ kind: 'tool', result: null, error: 'Stopped.' })

    const errored = fold([
      { type: 'tool-call', call: { tool: 'search', toolCallId: 'tool-6', query: 'atlas' } },
      { type: 'error', message: 'connection lost', messages: [] },
    ])
    expect(errored[0]).toMatchObject({ kind: 'tool', result: null, error: 'connection lost' })
  })
})

describe('buildHistory', () => {
  it('derives the model history from settled turns, tool messages included', () => {
    const turns: ChatTurn[] = [
      {
        id: 'turn-1',
        userText: 'where is the plan?',
        attachments: [],
        parts: [],
        responseMessages: [{ role: 'assistant', content: 'In [[Atlas]].' }],
        status: 'done',
      },
      {
        id: 'turn-2',
        userText: 'and the budget?',
        attachments: [],
        parts: [],
        responseMessages: [{ role: 'assistant', content: 'In [[Q3 Budget]].' }],
        status: 'done',
      },
    ]
    expect(buildHistory(turns)).toEqual([
      { role: 'user', content: 'where is the plan?' },
      { role: 'assistant', content: 'In [[Atlas]].' },
      { role: 'user', content: 'and the budget?' },
      { role: 'assistant', content: 'In [[Q3 Budget]].' },
    ])
  })

  it('omits turns that produced nothing — no dangling user messages', () => {
    const turns: ChatTurn[] = [
      {
        id: 'turn-1',
        // Failed before the provider replied (e.g. missing API key): the
        // transcript shows the error, the model history never saw it.
        userText: 'this one failed',
        attachments: [],
        parts: [{ kind: 'notice', tone: 'error', text: 'No API key found' }],
        responseMessages: [],
        status: 'done',
      },
      {
        id: 'turn-2',
        userText: 'this one worked',
        attachments: [],
        parts: [],
        responseMessages: [{ role: 'assistant', content: 'Answer.' }],
        status: 'done',
      },
    ]
    expect(buildHistory(turns)).toEqual([
      { role: 'user', content: 'this one worked' },
      { role: 'assistant', content: 'Answer.' },
    ])
  })

  it('resends attached images as image parts, text part only when present', () => {
    const photo: ChatAttachment = {
      id: 'att-1',
      name: 'cat.png',
      mediaType: 'image/png',
      dataUrl: 'data:image/png;base64,iVBORw==',
    }
    const turns: ChatTurn[] = [
      {
        id: 'turn-1',
        userText: '',
        attachments: [photo],
        parts: [],
        responseMessages: [{ role: 'assistant', content: 'A cat.' }],
        status: 'done',
      },
    ]
    expect(buildHistory(turns)).toEqual([
      {
        role: 'user',
        content: [
          { type: 'file', data: photo.dataUrl, mediaType: 'image/png', filename: 'cat.png' },
        ],
      },
      { role: 'assistant', content: 'A cat.' },
    ])
  })
})

describe('userMessage', () => {
  const photo: ChatAttachment = {
    id: 'att-1',
    name: 'cat.png',
    mediaType: 'image/png',
    dataUrl: 'data:image/png;base64,iVBORw==',
  }

  it('is plain text when nothing is attached', () => {
    expect(userMessage('hello', [])).toEqual({ role: 'user', content: 'hello' })
  })

  it('puts images before the text', () => {
    expect(userMessage('what is this?', [photo])).toEqual({
      role: 'user',
      content: [
        { type: 'file', data: photo.dataUrl, mediaType: 'image/png', filename: 'cat.png' },
        { type: 'text', text: 'what is this?' },
      ],
    })
  })

  it('omits the text part for a photo-only message', () => {
    expect(userMessage('', [photo])).toEqual({
      role: 'user',
      content: [{ type: 'file', data: photo.dataUrl, mediaType: 'image/png', filename: 'cat.png' }],
    })
  })

  it('inlines a text file as an <attached-file> block', () => {
    const csv: ChatAttachment = {
      id: 'att-3',
      name: 'sales.csv',
      mediaType: 'text/csv',
      dataUrl: `data:text/csv;base64,${btoa('month,total\njan,10')}`,
    }
    expect(userMessage('sum it', [csv])).toEqual({
      role: 'user',
      content: [
        {
          type: 'text',
          text: '<attached-file name="sales.csv">\nmonth,total\njan,10\n</attached-file>',
        },
        { type: 'text', text: 'sum it' },
      ],
    })
  })

  it('degrades a path-only attachment (hydration failed) to the text alone', () => {
    const onDisk: ChatAttachment = {
      id: 'att-2',
      name: 'dog.jpeg',
      mediaType: 'image/jpeg',
      path: '.kore/chat-attachments/conv-1/att-2.jpeg',
    }
    expect(userMessage('what is this?', [onDisk])).toEqual({
      role: 'user',
      content: 'what is this?',
    })
    expect(userMessage('what are these?', [photo, onDisk])).toEqual({
      role: 'user',
      content: [
        { type: 'file', data: photo.dataUrl, mediaType: 'image/png', filename: 'cat.png' },
        { type: 'text', text: 'what are these?' },
      ],
    })
  })
})

describe('settleNoteEdit', () => {
  const proposal: AssistantPart = {
    kind: 'tool',
    call: { tool: 'editNote', toolCallId: 'e1', path: 'notes/a.md' },
    result: {
      tool: 'editNote',
      toolCallId: 'e1',
      path: 'notes/a.md',
      oldText: 'a',
      newText: 'b',
      error: null,
      decision: 'pending',
    },
    error: null,
  }

  it('records the decision on that edit alone and skips refusals', () => {
    const refused: AssistantPart = {
      kind: 'tool',
      call: { tool: 'editNote', toolCallId: 'e2', path: 'notes/b.md' },
      result: {
        tool: 'editNote',
        toolCallId: 'e2',
        path: 'notes/b.md',
        oldText: '',
        newText: '',
        error: 'nope',
        decision: 'pending',
      },
      error: null,
    }
    const text: AssistantPart = { kind: 'text', text: 'Here you go.' }
    const settled = settleNoteEdit([text, proposal, refused], 'e1', 'accepted')
    expect(settled[0]).toBe(text)
    expect(settled[1]).toMatchObject({ result: { decision: 'accepted' } })
    expect(settled[2]).toBe(refused)
    expect(settleNoteEdit([refused], 'e2', 'rejected')[0]).toBe(refused)
  })

  it('records a decision on a proposed tag icon the same way', () => {
    const iconProposal: AssistantPart = {
      kind: 'tool',
      call: { tool: 'setTagIcon', toolCallId: 't1', tag: 'company' },
      result: {
        tool: 'setTagIcon',
        toolCallId: 't1',
        tag: 'company',
        path: 'tags/company.md',
        icon: 'icon:buildings',
        previousIcon: null,
        error: null,
        decision: 'pending',
      },
      error: null,
    }
    const settled = settleNoteEdit([proposal, iconProposal], 't1', 'rejected')
    expect(settled[0]).toBe(proposal)
    expect(settled[1]).toMatchObject({ result: { tool: 'setTagIcon', decision: 'rejected' } })
  })

  it('records a decision on a proposed tag schema the same way', () => {
    const schemaProposal: AssistantPart = {
      kind: 'tool',
      call: { tool: 'setTagSchema', toolCallId: 's1', tag: 'book' },
      result: {
        tool: 'setTagSchema',
        toolCallId: 's1',
        tag: 'book',
        path: 'tags/book.md',
        properties: [{ name: 'Author', key: 'author', type: 'text' }],
        previousProperties: [],
        renames: [],
        error: null,
        decision: 'pending',
      },
      error: null,
    }
    const settled = settleNoteEdit([proposal, schemaProposal], 's1', 'accepted')
    expect(settled[0]).toBe(proposal)
    expect(settled[1]).toMatchObject({ result: { tool: 'setTagSchema', decision: 'accepted' } })
  })

  it('records a decision on a proposed note type the same way', () => {
    const typeProposal: AssistantPart = {
      kind: 'tool',
      call: { tool: 'setNoteType', toolCallId: 'n1', path: 'notes/dispossessed.md', tag: 'book' },
      result: {
        tool: 'setNoteType',
        toolCallId: 'n1',
        path: 'notes/dispossessed.md',
        tag: 'book',
        remove: false,
        error: null,
        decision: 'pending',
      },
      error: null,
    }
    const settled = settleNoteEdit([proposal, typeProposal], 'n1', 'accepted')
    expect(settled[0]).toBe(proposal)
    expect(settled[1]).toMatchObject({ result: { tool: 'setNoteType', decision: 'accepted' } })
  })
})

describe('appendEvent agent steps', () => {
  const step = {
    id: 's1',
    tool: 'Read',
    label: 'Read',
    detail: 'notes/a.md',
    parentId: null,
    kind: 'read' as const,
    notePath: 'notes/a.md',
  }

  it('adds a step once, settles it with its outcome, and stops a dangling one on abort', () => {
    let parts = appendEvent([], { type: 'agent-step', step })
    parts = appendEvent(parts, { type: 'agent-step', step })
    expect(parts).toEqual([{ kind: 'step', step, outcome: null }])
    parts = appendEvent(parts, {
      type: 'agent-step-end',
      id: 's1',
      outcome: { error: null, summary: '3 lines' },
    })
    expect(parts[0]).toEqual({ kind: 'step', step, outcome: { error: null, summary: '3 lines' } })

    const dangling = appendEvent([], { type: 'agent-step', step })
    expect(appendEvent(dangling, { type: 'aborted', messages: [] })[0]).toEqual({
      kind: 'step',
      step,
      outcome: { error: 'Stopped.', summary: null },
    })
  })
})

describe('conversationContextNotes', () => {
  const turn = (notes: { path: string }[]) => ({
    id: Math.random().toString(),
    userText: 'q',
    attachments: [],
    parts: [
      { kind: 'text' as const, text: 'a' },
      {
        kind: 'context' as const,
        notes: notes.map((n) => ({ ...n, title: n.path, excerpt: '' })),
      },
    ],
    responseMessages: [],
    status: 'done' as const,
  })

  it('lists each note once, in first-use order', () => {
    const notes = conversationContextNotes([
      turn([{ path: 'a.md' }, { path: 'b.md' }]),
      turn([{ path: 'a.md' }, { path: 'c.md' }]),
      turn([{ path: 'a.md' }]),
    ])
    expect(notes.map((n) => n.path)).toEqual(['a.md', 'b.md', 'c.md'])
  })

  it('is empty for a conversation without context', () => {
    expect(conversationContextNotes([])).toEqual([])
  })
})
