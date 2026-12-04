import { useState, type ReactElement } from 'react'
import { checkMemoryHealth, type CyberBrainConfig, type MemoryHealth } from '@kore/core'
import { EpisodeDetail, EpisodeList, EpisodesEmpty } from '@/components/memory/memory-episodes'
import { MemoryKitUpdate } from '@/components/memory/memory-kit-update'
import {
  defaultMemoryView,
  MemoryOverviewSections,
  MemoryViewTabs,
  Section,
  type MemoryView,
} from '@/components/memory/memory-overview'
import { useCyberBrainConfig, useMemoryOverview } from '@/components/memory/use-memory'
import {
  MemoryPromptsDialog,
  type MemoryPromptTab,
} from '@/components/memory/memory-prompts-dialog'
import { Bot } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { PageLoading } from '@/components/page-loading'
import { EmptyState } from '@/components/ui/empty-state'
import { PageBody, PageHeader } from '@/components/ui/page-header'
import { useGraph } from '@/providers/graph-provider'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

/**
 * The Memory view (Plan 35, slice 3): what a cyber-brain vault remembers,
 * read from the kit's own files. Episodes first (one note per agent working
 * session, with the lines it changed and an Undo through the kit), then the
 * overview: NOW, the open loops, the decisions, and the run records of every
 * agent that wrote memory, Kore's chat included.
 * Every row opens the file it came from, so a wrong memory is fixed where
 * it lives. The health check runs the kit's own `check`.
 */
export function MemoryScreen(): ReactElement {
  const { data: config, isPending } = useCyberBrainConfig()
  if (isPending) {
    return <PageLoading label="Loading memory" className="h-full" />
  }
  if (config == null) {
    return (
      <div className="flex h-full min-h-0 flex-col overflow-auto">
        <PageHeader title="Memory" />
        <EmptyState
          icon={Bot}
          title="Memory isn’t set up in this vault"
          description="What your agents remember, decide and leave open shows here once the vault’s AGENTS.md sets up a memory contract."
          className="my-auto"
        />
      </div>
    )
  }
  return <MemoryOverviewView config={config} />
}

function MemoryOverviewView({ config }: { config: CyberBrainConfig }): ReactElement {
  const { graph } = useGraph()
  const { navigate } = useRouter()
  const [promptDialog, setPromptDialog] = useState<{
    open: boolean
    tab: MemoryPromptTab
  }>({
    open: false,
    tab: 'import',
  })
  const [view, setView] = useState<MemoryView | null>(null)
  const [selected, setSelected] = useState<string | null>(null)
  const { data, isError, refresh } = useMemoryOverview(config)
  const open = (path: string): void => navigate(routeForPath(path))

  if (isError) {
    return (
      <p role="alert" className="px-6 py-8 text-sm text-text-muted">
        Couldn’t read the memory files.
      </p>
    )
  }
  if (data === undefined) {
    return <PageLoading label="Loading memory" className="h-full" />
  }
  const shown = view ?? defaultMemoryView(data.episodes.length)
  const episode = data.episodes.find((entry) => entry.path === selected) ?? data.episodes[0] ?? null
  return (
    <>
      <PageHeader
        title="Memory"
        description={`What your agents did and learned, written as notes in this vault · cyber-brain ${config.version}`}
      >
        <MemoryViewTabs view={shown} episodes={data.episodes.length} onSelect={setView} />
        <Button
          size="xs"
          variant="outline"
          onClick={() => setPromptDialog({ open: true, tab: 'import' })}
        >
          Import memories
        </Button>
        <Button
          size="xs"
          variant="outline"
          onClick={() => setPromptDialog({ open: true, tab: 'instructions' })}
        >
          Agent instructions
        </Button>
      </PageHeader>
      <MemoryKitUpdate className="mb-5 ml-9 mr-7 max-w-6xl" />
      {shown === 'episodes' ? (
        <div className="grid max-w-6xl grid-cols-[minmax(16rem,22rem)_minmax(0,1fr)] items-start gap-6 pr-7 pb-10 pl-9">
          {data.episodes.length === 0 || episode === null ? (
            <EpisodesEmpty config={config} className="col-span-2 my-16" />
          ) : (
            <>
              <EpisodeList
                episodes={data.episodes}
                selected={episode.path}
                onSelect={setSelected}
              />
              <div className="sticky top-4 min-w-0 pt-2 pl-4">
                <EpisodeDetail
                  key={episode.path}
                  episode={episode}
                  config={config}
                  open={open}
                  canUndo={episode.path.startsWith(`${config.systemPath}/`)}
                  onUndone={() => {
                    setSelected(null)
                    refresh()
                  }}
                />
              </div>
            </>
          )}
        </div>
      ) : (
        <PageBody>
          {data.userPath !== null || data.soulPath !== null ? (
            <div className="flex flex-wrap items-center gap-3 text-xs text-text-muted">
              {data.userPath !== null ? (
                <button
                  type="button"
                  onClick={() => open(data.userPath!)}
                  className="underline-offset-2 hover:text-text hover:underline"
                >
                  Open USER.md
                </button>
              ) : null}
              {data.soulPath !== null ? (
                <button
                  type="button"
                  onClick={() => open(data.soulPath!)}
                  className="underline-offset-2 hover:text-text hover:underline"
                >
                  Open SOUL.md
                </button>
              ) : null}
            </div>
          ) : null}
          <MemoryOverviewSections data={data} open={open} />
          <HealthSection config={config} />
          <MemoryPromptsDialog
            open={promptDialog.open}
            tab={promptDialog.tab}
            onTabChange={(tab) => setPromptDialog((prev) => ({ ...prev, tab }))}
            onOpenChange={(isOpen) => setPromptDialog((prev) => ({ ...prev, open: isOpen }))}
            vaultName={graph?.name ?? 'Kore'}
            systemPath={config.systemPath}
          />
        </PageBody>
      )}
    </>
  )
}

function HealthSection({ config }: { config: CyberBrainConfig }): ReactElement {
  const { graph } = useGraph()
  const [busy, setBusy] = useState(false)
  const [health, setHealth] = useState<MemoryHealth | null>(null)
  async function run(): Promise<void> {
    if (graph === null) return
    setBusy(true)
    try {
      setHealth(await checkMemoryHealth(config, graph.generation))
    } finally {
      setBusy(false)
    }
  }
  return (
    <Section label="Health">
      <div className="mt-2 flex flex-col items-start gap-2 px-2.5 text-sm">
        <Button size="xs" variant="outline" disabled={busy} onClick={() => void run()}>
          {busy ? 'Checking…' : 'Run the memory check'}
        </Button>
        {health === null ? null : !health.ok ? (
          <p role="alert" className="text-xs text-destructive">
            {health.error}
          </p>
        ) : health.issues.length === 0 ? (
          <p className="text-xs text-text-secondary">No issues.</p>
        ) : (
          <ul className="flex flex-col gap-0.5 text-xs">
            {health.issues.map((issue, index) => (
              <li
                key={index}
                className={issue.level === 'error' ? 'text-destructive' : 'text-text-secondary'}
              >
                {issue.level}: {issue.where} — {issue.msg}
              </li>
            ))}
          </ul>
        )}
      </div>
    </Section>
  )
}
