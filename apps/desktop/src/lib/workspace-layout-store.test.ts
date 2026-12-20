import { describe, expect, it, vi } from 'vitest'
import type { OpenTab, WorkspaceLayout, WorkspaceTabs } from '@kore/core'
import { createWorkspaceLayoutStore } from './workspace-layout-store'

function note(path: string): OpenTab {
  return { kind: 'note', path, pinned: false }
}

function tabs(...paths: string[]): WorkspaceTabs {
  return { tabs: paths.map(note), activeKey: null }
}

function paths(workspace: WorkspaceTabs): string[] {
  return workspace.tabs.map((tab) => (tab.kind === 'note' ? tab.path : tab.kind))
}

function storeWith(load: () => Promise<WorkspaceLayout>) {
  const save = vi.fn((_layout: WorkspaceLayout) => Promise.resolve())
  const store = createWorkspaceLayoutStore({
    load,
    save,
    onLoadError: () => {},
    onSaveError: () => {},
  })
  return { store, save }
}

describe('createWorkspaceLayoutStore', () => {
  it('replays launch writes over the stored layout and saves each tick once', async () => {
    const { store, save } = storeWith(() => Promise.resolve({ '/g': tabs('stored.md') }))
    store.update('/g', (workspace) => ({
      ...workspace,
      tabs: [...workspace.tabs, note('launch.md')],
    }))
    expect(paths(store.tabsOf('/g'))).toEqual([])

    await store.hydrate()
    expect(paths(store.tabsOf('/g'))).toEqual(['stored.md', 'launch.md'])

    store.update('/g', (workspace) => ({ ...workspace, tabs: workspace.tabs.slice(0, 1) }))
    store.update('/other', () => tabs('x.md'))
    store.update('/other', (workspace) => workspace)
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(save).toHaveBeenCalledTimes(2)
    expect(save).toHaveBeenLastCalledWith({ '/g': tabs('stored.md'), '/other': tabs('x.md') })
  })

  it('never saves after a failed load, so an unread document is not wiped', async () => {
    const { store, save } = storeWith(() => Promise.reject(new Error('corrupt')))
    await store.hydrate()
    store.update('/g', () => tabs('session.md'))
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(paths(store.tabsOf('/g'))).toEqual(['session.md'])
    expect(save).not.toHaveBeenCalled()
  })
})
