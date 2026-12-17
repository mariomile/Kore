import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { CloudNoteVersion } from '@kore/core'
import '@/test-utils/locator'
import { VersionsList, versionSummary } from './versions-list'

/** A note's Versions list: who wrote each version, what it changed, by day. */

const prefs = { timeFormat: '24h', dateFormat: 'iso' } as const
const today = new Date()
const yesterday = new Date(Date.now() - 24 * 60 * 60_000)

function version(overrides: Partial<CloudNoteVersion>): CloudNoteVersion {
  return {
    id: 1,
    writer: { kind: 'device', name: 'Mac', device: 'mac', self: true },
    writtenAt: today.toISOString(),
    source: '# N\n',
    why: null,
    change: { added: 1, removed: 0 },
    ...overrides,
  }
}

afterEach(cleanup)

describe('VersionsList', () => {
  it('names each writer and groups the versions by day, the current text first', async () => {
    const onSelect = vi.fn()
    await render(
      <VersionsList
        versions={[
          version({ id: null, change: { added: 2, removed: 1 } }),
          version({
            id: 7,
            writer: { kind: 'agent', name: 'Claude' },
            writtenAt: yesterday.toISOString(),
            change: { added: 3, removed: 0 },
          }),
          version({
            id: 3,
            writer: { kind: 'device', name: 'iPhone', device: 'iphone', self: false },
            writtenAt: yesterday.toISOString(),
            change: 'created',
          }),
        ]}
        selected={0}
        onSelect={onSelect}
        prefs={prefs}
      />,
    )
    const todayGroup = page.getByRole('region', { name: 'Today' })
    await expect.element(todayGroup.getByText('This Mac')).toBeVisible()
    await expect.element(todayGroup.getByText('+2 −1 lines')).toBeVisible()
    await expect.element(todayGroup.getByText('Now')).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: /This Mac/ }))
      .toHaveAttribute('aria-current', 'true')
    await expect.element(page.getByText('Claude')).toBeVisible()
    await expect.element(page.getByText('Created')).toBeVisible()
    await userEvent.click(page.getByRole('button', { name: /iPhone/ }))
    expect(onSelect).toHaveBeenCalledWith(2)
  })
})

describe('versionSummary', () => {
  it('says what a version did in a few words', () => {
    expect(versionSummary(version({ change: { added: 1, removed: 0 } }))).toBe('+1 line')
    expect(versionSummary(version({ change: { added: 0, removed: 0 } }))).toBe('Properties changed')
    expect(versionSummary(version({ change: null }))).toBe('Earliest kept')
    expect(versionSummary(version({ why: 'Restored the version of 2026-12-12T10:00:00Z' }))).toBe(
      'Restored a version',
    )
    expect(versionSummary(version({ why: 'Tidy the agenda' }))).toBe('“Tidy the agenda”')
  })
})
