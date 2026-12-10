import { describe, expect, it } from 'vitest'
import { agentMarkElement } from './agent-live-plugin'

describe('agentMarkElement', () => {
  it('opens onto the reason the agent gave, and back to who wrote it', () => {
    const mark = agentMarkElement({
      agent: 'Claude',
      writing: false,
      detail: '9:41',
      why: 'Logged the call',
      actions: [{ label: 'Keep', run: () => {} }],
    })
    const name = mark.querySelector('.kore-agent-mark-name')!
    const buttons = [...mark.querySelectorAll('button')]
    expect(buttons.map((button) => button.textContent)).toEqual(['Keep', 'Why'])
    expect(name.textContent).toBe('Claude · 9:41')
    buttons[1]!.click()
    expect(name.textContent).toBe('“Logged the call”')
    expect(buttons[1]!.getAttribute('aria-pressed')).toBe('true')
    buttons[1]!.click()
    expect(name.textContent).toBe('Claude · 9:41')
  })

  it('has no Why button when the agent gave no reason', () => {
    const mark = agentMarkElement({ agent: 'Claude', writing: false, actions: [] })
    expect(mark.querySelector('button')).toBeNull()
  })
})
