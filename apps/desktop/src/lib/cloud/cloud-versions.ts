import { useMemo } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  createNoteIfAbsent,
  emitFileChanges,
  indexNote,
  noteFileStem,
  noteVersionTimeline,
  restoredNotePath,
  RESTORE_NAME_ATTEMPTS,
  versionWriter,
  writeNote,
  type CloudKeptVersion,
  type CloudNoteVersion,
  type KoreCloudDevice,
  type VersionWriter,
} from '@kore/core'
import { useNoteSource } from '@/lib/notes/use-note-source'
import { invalidateIndexQueries } from '@/lib/query-client'
import { useCloudSync } from '@/providers/cloud-sync-provider'
import { useGraph } from '@/providers/graph-provider'

/**
 * Kore Cloud's Versions and Recently deleted, for the Mac rail, the iPhone
 * sheet and the trash page alike (Mario, 2026-12-13): the queries, and the
 * one way a kept text comes back (written to disk like any edit, so sync
 * sends it on, with its reason so Kore Cloud keeps what it replaces).
 */

/** How many kept texts the Versions list loads. */
const VERSIONS_LIMIT = 50

function versionsKey(url: string | undefined, path: string) {
  return ['kore-cloud', url, 'versions', path] as const
}
const trashKey = (url: string | undefined) => ['kore-cloud', url, 'trash'] as const

/** The devices that sync this vault, to name who wrote each version. */
function useCloudDevices(): readonly KoreCloudDevice[] {
  const cloud = useCloudSync()
  const client = cloud?.client ?? null
  const { data } = useQuery({
    queryKey: ['kore-cloud', cloud?.access?.url, 'devices'],
    enabled: client !== null,
    staleTime: 5 * 60_000,
    queryFn: async () => (client === null ? [] : (await client.devices()).devices),
  })
  return data ?? []
}

/** Who made a write, from its author and device, as Versions and the trash name them. */
export function useWriterOf(): (
  author: string | null,
  device: string | null | undefined,
) => VersionWriter {
  const access = useCloudSync()?.access ?? null
  const devices = useCloudDevices()
  return useMemo(() => {
    const self = { role: access?.role ?? 'owner', deviceId: access?.deviceId ?? null } as const
    return (author, device) => versionWriter(author, device, devices, self)
  }, [access, devices])
}

export interface CloudNoteVersions {
  /** False while Kore Cloud is off for this vault: the panel falls back to the git history. */
  available: boolean
  /** Newest first, the current text on top; empty while loading. */
  versions: CloudNoteVersion[]
  pending: boolean
  failed: boolean
}

/** A note's versions from Kore Cloud, with this disk's text as the current one. */
export function useCloudNoteVersions(path: string): CloudNoteVersions {
  const cloud = useCloudSync()
  const client = cloud?.client ?? null
  const access = cloud?.access ?? null
  const devices = useCloudDevices()
  const { source } = useNoteSource(path)
  const history = useQuery({
    queryKey: versionsKey(access?.url, path),
    enabled: client !== null,
    staleTime: 15_000,
    queryFn: async () => {
      if (client === null) {
        throw new Error('Kore Cloud is off')
      }
      return await client.history(path, VERSIONS_LIMIT)
    },
  })
  const versions = useMemo(
    () =>
      history.data === undefined || access === null || typeof source !== 'string'
        ? []
        : noteVersionTimeline({
            history: history.data,
            current: source,
            devices,
            self: { role: access.role, deviceId: access.deviceId },
            now: new Date().toISOString(),
          }),
    [history.data, access, source, devices],
  )
  return {
    available: client !== null,
    versions,
    pending: history.isPending,
    failed: history.isError,
  }
}

/** Notes deleted on any device that Kore Cloud still keeps, newest first. */
export function useCloudTrash(): {
  available: boolean
  notes: CloudKeptVersion[]
  pending: boolean
  failed: boolean
} {
  const cloud = useCloudSync()
  const client = cloud?.client ?? null
  const trash = useQuery({
    queryKey: trashKey(cloud?.access?.url),
    enabled: client !== null,
    staleTime: 15_000,
    queryFn: async () => {
      if (client === null) {
        throw new Error('Kore Cloud is off')
      }
      return await client.trash()
    },
  })
  return {
    available: client !== null,
    notes: trash.data ?? [],
    pending: trash.isPending && client !== null,
    failed: trash.isError,
  }
}

/** Bring kept texts back: a version over a note, or a deleted note into its folder. */
export function useCloudRestore(): {
  /** Write `source` over the note at `path`, keeping its current text in Kore Cloud. */
  restoreVersion: (path: string, source: string, why: string) => Promise<void>
  /** Bring a deleted note back where it was (beside it, if that name is taken); its path. */
  restoreDeleted: (note: CloudKeptVersion) => Promise<string>
} {
  const cloud = useCloudSync()
  const { graph, indexGeneration } = useGraph()
  const queryClient = useQueryClient()
  const generation = graph?.generation ?? null
  const url = cloud?.access?.url

  const settle = async (path: string, source: string): Promise<void> => {
    if (indexGeneration !== null) {
      await indexNote(path, { generation: indexGeneration, content: source })
    }
    emitFileChanges([{ path, kind: 'upsert' }])
    invalidateIndexQueries()
    await queryClient.invalidateQueries({ queryKey: ['kore-cloud', url] })
  }

  return {
    restoreVersion: async (path, source, why) => {
      if (generation === null) {
        throw new Error('No vault is open')
      }
      cloud?.noteReason(path, why)
      await writeNote(path, source, generation)
      await settle(path, source)
    },
    restoreDeleted: async (note) => {
      const client = cloud?.client ?? null
      if (generation === null || client === null) {
        throw new Error('Kore Cloud is off')
      }
      const { source } = await client.keptVersion(note.id)
      for (let attempt = 0; attempt < RESTORE_NAME_ATTEMPTS; attempt += 1) {
        const path = restoredNotePath(note.path, attempt)
        const outcome = await createNoteIfAbsent(path, source, generation)
        if (outcome.kind === 'created') {
          await settle(path, source)
          return path
        }
      }
      throw new Error(`Every name for ${noteFileStem(note.path)} is taken`)
    },
  }
}
