import { render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { describe, expect, it, vi } from 'vitest'
import type { ChangelogRelease } from '@kore/core'
import { WhatsNewReleases } from './whats-new-releases'

function release(version: string, item: string): ChangelogRelease {
  return { version, date: '2026-12-10', groups: [{ kind: 'new', items: [item] }] }
}

// Eleven releases, newest first: enough to page past the first eight.
const RELEASES = Array.from({ length: 11 }, (_, index) =>
  release(`0.${190 - index}.0`, `Change in 0.${190 - index}`),
)

vi.mock('@/lib/changelog', () => ({ loadChangelog: async () => RELEASES }))

describe('WhatsNewReleases', () => {
  it('starts at the installed version and pages through older ones', async () => {
    render(<WhatsNewReleases current="0.189.0" since={null} dateFormat="mdy" />)

    const installed = page.getByRole('article', { name: 'Kore T 0.189.0' })
    await expect.element(installed).toHaveTextContent('Installed')
    await expect.element(installed).toHaveTextContent('Change in 0.189')
    // A release newer than the running build is not listed.
    await expect.element(page.getByText('Change in 0.190')).not.toBeInTheDocument()
    await expect.element(page.getByText('Change in 0.182')).toBeInTheDocument()
    await expect.element(page.getByText('Change in 0.181')).not.toBeInTheDocument()

    await userEvent.click(page.getByRole('button', { name: 'Show more' }))
    await expect.element(page.getByText('Change in 0.180')).toBeInTheDocument()
  })

  it('leads with the releases since the last version after an update', async () => {
    render(<WhatsNewReleases current="0.189.0" since="0.187.0" dateFormat="mdy" />)

    await expect
      .element(page.getByRole('heading', { name: 'New in this update' }))
      .toBeInTheDocument()
    await expect.element(page.getByText('Change in 0.188')).toBeInTheDocument()
    await expect.element(page.getByText('Change in 0.187')).not.toBeInTheDocument()

    await userEvent.click(page.getByRole('button', { name: 'Show earlier versions' }))
    await expect.element(page.getByRole('heading', { name: 'Earlier' })).toBeInTheDocument()
    await expect.element(page.getByText('Change in 0.187')).toBeInTheDocument()
  })

  it('lists everything when the running build is not in the changelog', async () => {
    render(<WhatsNewReleases current="0.0.0" since={null} dateFormat="mdy" />)
    await expect.element(page.getByText('Change in 0.190')).toBeInTheDocument()
  })
})
