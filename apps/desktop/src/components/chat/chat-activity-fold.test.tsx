import { describe, expect, it } from 'vitest'
import { render } from 'vitest-browser-react'
import { ChatActivityFold } from './chat-activity-fold'

function fold(turnStatus: 'streaming' | 'done', liveLabel: string | null = null) {
  return (
    <ChatActivityFold
      count={3}
      failed={1}
      working={liveLabel !== null}
      liveLabel={liveLabel}
      turnStatus={turnStatus}
      label="Tool activity"
    >
      <li>Searched “Captoo”</li>
    </ChatActivityFold>
  )
}

describe('ChatActivityFold', () => {
  it('stays open while the turn streams, showing the live step', async () => {
    const view = await render(fold('streaming', 'Reading Captoo.io'))
    await expect.element(view.getByText('Working')).toBeVisible()
    await expect.element(view.getByText('Reading Captoo.io')).toBeVisible()
    await expect.element(view.getByText('Searched “Captoo”')).toBeVisible()
  })

  it('folds a settled turn into one line, failures counted quietly', async () => {
    const view = await render(fold('done'))
    const header = view.getByRole('button', { name: /Worked · 3 steps/ })
    await expect.element(header).toHaveAttribute('aria-expanded', 'false')
    await expect.element(view.getByText('· 1 didn’t work')).toBeVisible()
    expect(view.container.textContent).not.toContain('Searched')
    await header.click()
    await expect.element(view.getByText('Searched “Captoo”')).toBeVisible()
  })
})
