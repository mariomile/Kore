import { useState, type ReactElement } from 'react'
import { Bot, Trash } from '@/components/icons'
import { deleteNote, errorMessage, isCliAgentProvider, type AgentProfile } from '@kore/core'
import { Button } from '@/components/ui/button'
import { toast } from '@/components/ui/toast'
import { cn } from '@/lib/utils'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import { SettingsSection } from '@/components/settings/section'
import { NewAgentDialog, providerLabel } from './new-agent-dialog'
import { useActiveAgentProfile, useAgentProfiles } from './use-agent-profiles'

/**
 * Settings → AI in Kore → Personalities: who the AI is in a chat. Each one is
 * a folder under `agents/`: a soul (who it is, the user's file) and a memory
 * (what it learns, its own file). One is active at a time; its soul and
 * memory ride into every chat. Everything is plain markdown, so Soul and
 * Memory open in the ordinary editor.
 */
export function AiPersonalitiesSection(): ReactElement {
  const { graph } = useGraph()
  const { settings, updateSettings } = useSettings()
  const { navigate } = useRouter()
  const { profiles, pending, refresh } = useAgentProfiles()
  const [createOpen, setCreateOpen] = useState(false)
  const generation = graph?.generation ?? null
  const active = useActiveAgentProfile()
  const activeSlug = active.profile?.slug ?? active.slug

  const openNote = (path: string): void => {
    navigate({ kind: 'note', path })
  }

  const activate = (profile: AgentProfile | null): void => {
    updateSettings({ activeAgentProfile: profile?.slug ?? null })
    // A pinned CLI provider also steers the chat model, when it is configured.
    if (profile?.provider != null) {
      const configured = settings.aiProviders.find((entry) => entry.provider === profile.provider)
      if (configured !== undefined && isCliAgentProvider(configured.provider)) {
        updateSettings({
          chatModelSelection: { configId: configured.id, modelId: profile.model ?? 'default' },
        })
      }
    }
  }

  const remove = async (profile: AgentProfile): Promise<void> => {
    if (generation === null) {
      return
    }
    try {
      await deleteNote(profile.soulPath, generation)
      await deleteNote(profile.memoryPath, generation).catch(() => {
        // A profile without a memory file is still fully deleted.
      })
    } catch (cause: unknown) {
      toast.add({ type: 'error', title: errorMessage(cause) })
    }
    if (activeSlug === profile.slug) {
      updateSettings({ activeAgentProfile: null })
    }
    refresh()
  }

  return (
    <SettingsSection id="ai-personalities">
      <div className="flex flex-col gap-1.5 p-1.5">
        <div className="flex items-center gap-3 px-2.5 py-1.5">
          <p className="min-w-0 flex-1 text-xs text-text-muted">
            A soul (who it is, your file) and a memory (what it learns). The active one rides into
            every chat.
          </p>
          <Button type="button" size="sm" className="shrink-0" onClick={() => setCreateOpen(true)}>
            New personality
          </Button>
        </div>

        <button
          type="button"
          onClick={() => activate(null)}
          aria-pressed={activeSlug === null}
          className={cn(
            'flex w-full items-center gap-3 rounded-xl px-2.5 py-2 text-left transition-colors duration-100',
            activeSlug === null ? 'bg-surface' : 'hover:bg-surface-hover',
          )}
        >
          <PersonalityMark />
          <div className="min-w-0 flex-1">
            <span className="text-sm font-medium text-text">Plain assistant</span>
            <p className="text-xs text-text-muted">No soul, the default memory.</p>
          </div>
          {activeSlug === null ? <span className="text-xs text-accent">Active</span> : null}
        </button>

        {profiles.map((profile) => (
          <div
            key={profile.slug}
            className={cn(
              'rounded-xl px-2.5 py-2 transition-colors duration-100',
              activeSlug === profile.slug ? 'bg-surface' : 'hover:bg-surface-hover',
            )}
          >
            <div className="flex items-center gap-3">
              <PersonalityMark />
              <div className="min-w-0 flex-1">
                <span className="text-sm font-medium text-text">{profile.name}</span>
                <p className="truncate text-xs text-text-muted">
                  agents/{profile.slug}
                  {profile.provider === null ? '' : ` · ${providerLabel(profile.provider)}`}
                  {profile.model === null ? '' : ` · ${profile.model}`}
                </p>
              </div>
              {activeSlug === profile.slug ? (
                <span className="text-xs text-accent">Active</span>
              ) : (
                <Button type="button" variant="outline" size="sm" onClick={() => activate(profile)}>
                  Use
                </Button>
              )}
            </div>
            <div className="mt-1 flex items-center gap-1 pl-11">
              <Button
                type="button"
                variant="ghost"
                size="sm"
                onClick={() => openNote(profile.soulPath)}
              >
                Soul
              </Button>
              <Button
                type="button"
                variant="ghost"
                size="sm"
                onClick={() => openNote(profile.memoryPath)}
              >
                Memory
              </Button>
              <Button
                type="button"
                variant="ghost"
                size="icon-sm"
                aria-label={`Delete ${profile.name}`}
                className="ml-auto text-text-muted hover:text-destructive"
                onClick={() => void remove(profile)}
              >
                <Trash aria-hidden className="size-4" />
              </Button>
            </div>
          </div>
        ))}

        {pending ? <p className="px-2.5 py-2 text-sm text-text-muted">Loading…</p> : null}
      </div>

      <NewAgentDialog
        open={createOpen}
        onOpenChange={setCreateOpen}
        onCreated={(profile) => {
          refresh()
          activate(profile)
          openNote(profile.soulPath)
        }}
      />
    </SettingsSection>
  )
}

function PersonalityMark(): ReactElement {
  return (
    <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface-active text-text-secondary">
      <Bot aria-hidden className="size-4" />
    </span>
  )
}
