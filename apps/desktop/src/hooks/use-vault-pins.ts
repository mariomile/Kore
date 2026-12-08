import { useCallback, useMemo } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  errorMessage,
  movedVaultPin,
  pinnedPlaces,
  readVaultPins,
  toggledVaultPin,
  typeFolderIcons,
  updateVaultPins,
  vaultPinKey,
  type PinnedPlace,
  type VaultPin,
} from '@kore/core'
import { toast } from '@/components/ui/toast'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useFolderTree } from '@/hooks/use-folder-tree'
import { useTagIcons, useTagTypes } from '@/hooks/use-tag-icons'
import { useTypeShelves } from '@/hooks/use-type-shelves'
import { useGraph } from '@/providers/graph-provider'

export interface VaultPins {
  /** The pinned folders and types as rows, in the user's order. */
  places: readonly PinnedPlace[]
  isPinned: (pin: VaultPin) => boolean
  /** Pin `pin` at the end, or unpin it when it is already pinned. */
  toggle: (pin: VaultPin) => void
  /** Move the pin keyed `from` to where the pin keyed `to` sits. */
  move: (from: string, to: string) => void
}

const NONE: VaultPin[] = []

/** Writes queue up, so two quick changes land in the order they were made. */
let writes: Promise<void> = Promise.resolve()

/**
 * The folders and types pinned to the open vault (`pinned` in `.kore.json`,
 * see `storedVaultPins`): the Mac sidebar's Pinned shelf and the iPhone
 * Notes home both draw these. A change shows at once, then is written
 * against the file's current contents so a key another device or Kore
 * Native wrote meanwhile survives; a failed write says so and puts the list
 * back. An unreadable file pins nothing.
 */
export function useVaultPins(): VaultPins {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const queryClient = useQueryClient()
  const queryKey = useMemo(() => ['vault-settings', graph?.root, 'pins'], [graph])
  const tree = useFolderTree()
  const { types } = useTypeShelves()
  const typeIcons = useTagIcons()
  const tagTypes = useTagTypes()

  const { data } = useQuery({
    queryKey,
    queryFn: () => readVaultPins(graph?.generation ?? 0),
    enabled: bridgeReady && graph !== null,
    staleTime: Infinity,
    // Retrying won't fix a bad hand edit; the next vault open reads it again.
    retry: false,
  })
  const pins = data ?? NONE

  const folderIcons = useMemo(() => typeFolderIcons(tagTypes), [tagTypes])
  const places = useMemo(
    () => pinnedPlaces(pins, { tree, types, typeIcons, folderIcons }),
    [pins, tree, types, typeIcons, folderIcons],
  )
  const keys = useMemo(() => new Set(pins.map(vaultPinKey)), [pins])
  const isPinned = useCallback((pin: VaultPin) => keys.has(vaultPinKey(pin)), [keys])

  const change = useCallback(
    (apply: (current: readonly VaultPin[]) => VaultPin[], failure: string): void => {
      if (graph === null) {
        return
      }
      const previous = queryClient.getQueryData<VaultPin[]>(queryKey) ?? NONE
      const shown = apply(previous)
      queryClient.setQueryData(queryKey, shown)
      writes = writes.then(async () => {
        try {
          await updateVaultPins(apply, graph.generation)
        } catch (cause) {
          if (queryClient.getQueryData(queryKey) === shown) {
            queryClient.setQueryData(queryKey, previous)
          }
          toast.add({ type: 'error', title: failure, description: errorMessage(cause) })
        }
      })
    },
    [graph, queryClient, queryKey],
  )

  const toggle = useCallback(
    (pin: VaultPin): void =>
      change(
        (current) => toggledVaultPin(current, pin),
        keys.has(vaultPinKey(pin)) ? "Couldn't unpin" : "Couldn't pin",
      ),
    [change, keys],
  )
  const move = useCallback(
    (from: string, to: string): void =>
      change((current) => movedVaultPin(current, from, to), "Couldn't reorder Pinned"),
    [change],
  )

  return { places, isPinned, toggle, move }
}
