import { describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import { ChatThinking, thinkingHeadline, thoughtForLabel } from './chat-thinking'

// The summary's markdown rendering is the preview's own concern (and needs
// the settings provider); here it only has to show up.
vi.mock('@/editor/markdown-preview', () => ({
  MarkdownPreview: ({ content }: { content: string }) => <p>{content}</p>,
}))

describe('thinkingHeadline', () => {
  it('names the newest bold heading of the summary', () => {
    expect(thinkingHeadline('**Reading notes**\n\nFirst.\n\n**Drafting the answer**\n\nNext')).toBe(
      'Drafting the answer',
    )
    expect(thinkingHeadline('no heading yet')).toBeNull()
  })
})

describe('thoughtForLabel', () => {
  it('reads in seconds under a minute, then minutes', () => {
    expect(thoughtForLabel(400)).toBe('Thought')
    expect(thoughtForLabel(12_300)).toBe('Thought for 12s')
    expect(thoughtForLabel(125_000)).toBe('Thought for 2m')
  })
})

describe('ChatThinking', () => {
  it('shows what the model is on while it thinks', async () => {
    const view = await render(
      <ChatThinking
        part={{ kind: 'thinking', text: '**Reading notes**\n\n…', durationMs: null }}
      />,
    )
    await expect.element(view.getByText('Reading notes')).toBeInTheDocument()
  })

  it('folds into "Thought for Ns" and opens the summary on tap', async () => {
    const view = await render(
      <ChatThinking
        part={{ kind: 'thinking', text: 'Checked the weekly note.', durationMs: 4000 }}
      />,
    )
    const toggle = view.getByRole('button', { name: 'Thought for 4s' })
    await expect.element(toggle).toHaveAttribute('aria-expanded', 'false')
    expect(view.getByText('Checked the weekly note.').query()).toBeNull()
    await toggle.click()
    await expect.element(view.getByText('Checked the weekly note.')).toBeInTheDocument()
  })

  it('has nothing to open when the provider sent no summary', async () => {
    const view = await render(
      <ChatThinking part={{ kind: 'thinking', text: '', durationMs: 3000 }} />,
    )
    await expect.element(view.getByText('Thought for 3s')).toBeInTheDocument()
    expect(view.getByRole('button').query()).toBeNull()
  })
})
