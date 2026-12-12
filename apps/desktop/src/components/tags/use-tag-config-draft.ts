import { useEffect, useMemo, useState } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import {
  foldTag,
  isPropertyKey,
  tagDefinitionPath,
  listTagParentCandidates,
  listTemplates,
  type TagProperty,
  type TemplateEntry,
} from '@kore/core'
import { toast } from '@/components/ui/toast'
import { tagTypeQueryKey } from '@/hooks/use-tag-type'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { moveTagDefinition } from '@/lib/tags/move-tag-definition'
import type { TagSchemaPreset } from '@/lib/tags/schema-presets'
import {
  migrateOptionRenames,
  migratePropertyRenames,
  planPropertyRenames,
  type PendingRename,
} from '@/lib/tags/schema-renames'
import { readTagDefinition, saveTagType } from '@/lib/tags/tag-type-write'
import { useGraph } from '@/providers/graph-provider'
import {
  draftsForNewSchema,
  draftOptionChanges,
  draftsFromSchema,
  schemaFromDrafts,
  type PropertyDraft,
} from './tag-config-drafts'

/** Everything Save writes, as one comparable string: the dirty check. */
function draftSnapshot(state: {
  drafts: readonly PropertyDraft[]
  template: string | null
  folder: string | null
  icon: string | null
  parents: readonly string[]
}): string {
  return JSON.stringify([state.drafts, state.template, state.folder, state.icon, state.parents])
}

/** A fresh, empty schema row. */
function blankDraft(rowId: number): PropertyDraft {
  return {
    rowId,
    name: '',
    key: '',
    originalKey: null,
    type: 'text',
    options: [],
    target: '',
    rollupRelation: '',
    rollupProperty: '',
    rollupAggregation: 'count',
    reverseTag: '',
    reverseProperty: '',
    formulaExpression: '',
    startingKind: 'none',
    startingFixed: '',
  }
}

export interface TagConfigDraft {
  /** The tag being configured (display casing). */
  tag: string
  loading: boolean
  /** Something was edited since the settings loaded: closing would lose it. */
  dirty: boolean
  /** An unmarked note already sits at `tags/<key>.md`; saving converts it. */
  needsConversion: boolean
  drafts: PropertyDraft[]
  /** What the drafts unlock, live (the views strip re-renders per keystroke). */
  liveSchema: TagProperty[]
  invalidNameRowIds: ReadonlySet<number>
  invalidKeyRowIds: ReadonlySet<number>
  hasInvalidRows: boolean
  /** The row whose name input takes focus: the one "Add property" just made. */
  focusRowId: number | null
  icon: string | null
  setIcon: (icon: string | null) => void
  template: string | null
  setTemplate: (template: string | null) => void
  /** The type's home folder (`folder:`): where its new notes are born. */
  folder: string | null
  setFolder: (folder: string | null) => void
  templates: TemplateEntry[]
  parents: string[]
  setParents: (parents: string[]) => void
  parentCandidates: string[]
  updateDraft: (rowId: number, patch: Partial<PropertyDraft>) => void
  moveDraft: (rowId: number, delta: -1 | 1) => void
  /** Move a row to another row's position (a drag reorder). */
  moveDraftTo: (rowId: number, overRowId: number) => void
  /** Add an empty row and return its id. */
  addDraft: () => number
  /** Append a ready-made property (a view's missing one); returns its row id. */
  addProperty: (property: TagProperty) => number
  /** Delete a property from the draft; {@link removedDraft} keeps the way back. */
  removeDraft: (rowId: number) => void
  /** The property deleted last, until it is restored: the surfaces offer Undo for it. */
  removedDraft: PropertyDraft | null
  /** Put the property deleted last back in its place; returns its row id. */
  restoreRemovedDraft: () => number | null
  seedPreset: (preset: TagSchemaPreset) => void
  saving: boolean
  /** Renames that still hold values on notes, waiting for migrate-or-keep. */
  pendingRenames: PendingRename[] | null
  cancelPendingRenames: () => void
  /** Save, first stopping on renames that would orphan stored values. */
  save: () => Promise<void>
  /** Save now, migrating the given renames' values when `migrate`. */
  performSave: (renames: PendingRename[], migrate: boolean) => Promise<void>
  /**
   * Move this type onto `nextTag` (the tag its notes actually carry): the
   * edits so far are saved, then the definition note moves to
   * `tags/<nextTag>.md` with its body and views. Resolves with whether it
   * moved; the caller reopens the settings on the new tag.
   */
  rebindTo: (nextTag: string) => Promise<boolean>
}

/**
 * The editing state behind a tag's type configuration (TDR 0005): the
 * property drafts, icon, template and parents loaded from `tags/<key>.md`,
 * their validation, and the save with its rename migration. Shared by the
 * desktop dialog and the phone's bottom sheet, so the two surfaces differ
 * only in layout and can never save differently.
 */
export function useTagConfigDraft(tag: string, onSaved: () => void): TagConfigDraft {
  const { graph, indexGeneration } = useGraph()
  const [exists, setExists] = useState(false)
  const queryClient = useQueryClient()
  const [loading, setLoading] = useState(true)
  const [needsConversion, setNeedsConversion] = useState(false)
  const [drafts, setDrafts] = useState<PropertyDraft[]>([])
  const [nextRowId, setNextRowId] = useState(0)
  const [focusRowId, setFocusRowId] = useState<number | null>(null)
  const [saving, setSaving] = useState(false)
  const [pendingRenames, setPendingRenames] = useState<PendingRename[] | null>(null)
  const [template, setTemplate] = useState<string | null>(null)
  const [templates, setTemplates] = useState<TemplateEntry[]>([])
  const [folder, setFolder] = useState<string | null>(null)
  const [icon, setIcon] = useState<string | null>(null)
  // The tags this one builds on (Plan 33 B2) and the ones it may pick.
  const [parents, setParents] = useState<string[]>([])
  const [parentCandidates, setParentCandidates] = useState<string[]>([])
  // What the settings loaded with; null until then.
  const [baseline, setBaseline] = useState<string | null>(null)
  // The property deleted last and where it sat, for Undo.
  const [removed, setRemoved] = useState<{ draft: PropertyDraft; index: number } | null>(null)

  useEffect(() => {
    let active = true
    void (async () => {
      const definition = await readTagDefinition(tag)
      if (active) {
        setExists(definition.exists)
      }
      let available: TemplateEntry[] = []
      try {
        available = await listTemplates()
      } catch {
        available = []
      }
      let candidates: string[] = []
      try {
        candidates = await listTagParentCandidates(tag)
      } catch {
        candidates = []
      }
      if (!active) {
        return
      }
      setNeedsConversion(definition.needsConversion)
      const rows = draftsFromSchema(definition.properties)
      setDrafts(rows)
      setNextRowId(rows.length)
      setTemplate(definition.template)
      setFolder(definition.folder)
      setTemplates(available)
      setIcon(definition.icon)
      setParents(definition.parents)
      setParentCandidates(candidates)
      setBaseline(
        draftSnapshot({
          drafts: rows,
          template: definition.template,
          folder: definition.folder,
          icon: definition.icon,
          parents: definition.parents,
        }),
      )
      setLoading(false)
    })()
    return () => {
      active = false
    }
  }, [tag])

  // Name and key problems are tracked apart: a missing name only marks its
  // input, while a bad or duplicate key must pop the (normally folded) key
  // editor open on its row.
  const { invalidNameRowIds, invalidKeyRowIds } = useMemo(() => {
    const names = new Set<number>()
    const keys = new Set<number>()
    const seenKeys = new Set<string>()
    for (const draft of drafts) {
      if (draft.name.trim() === '') {
        names.add(draft.rowId)
      }
      if (!isPropertyKey(draft.key) || seenKeys.has(draft.key)) {
        keys.add(draft.rowId)
      }
      seenKeys.add(draft.key)
    }
    return { invalidNameRowIds: names, invalidKeyRowIds: keys }
  }, [drafts])
  const hasInvalidRows = invalidNameRowIds.size > 0 || invalidKeyRowIds.size > 0
  const liveSchema = useMemo(() => schemaFromDrafts(drafts), [drafts])
  const dirty = useMemo(
    () =>
      baseline !== null && baseline !== draftSnapshot({ drafts, template, folder, icon, parents }),
    [baseline, drafts, template, folder, icon, parents],
  )

  const updateDraft = (rowId: number, patch: Partial<PropertyDraft>): void => {
    setDrafts((current) =>
      current.map((draft) => (draft.rowId === rowId ? { ...draft, ...patch } : draft)),
    )
  }

  const moveDraftTo = (rowId: number, overRowId: number): void => {
    setDrafts((current) => {
      const index = current.findIndex((draft) => draft.rowId === rowId)
      const target = current.findIndex((draft) => draft.rowId === overRowId)
      if (index < 0 || target < 0 || index === target) {
        return current
      }
      const next = [...current]
      const [moved] = next.splice(index, 1)
      next.splice(target, 0, moved!)
      return next
    })
  }

  const moveDraft = (rowId: number, delta: -1 | 1): void => {
    setDrafts((current) => {
      const index = current.findIndex((draft) => draft.rowId === rowId)
      const target = index + delta
      if (index < 0 || target < 0 || target >= current.length) {
        return current
      }
      const next = [...current]
      const [moved] = next.splice(index, 1)
      next.splice(target, 0, moved!)
      return next
    })
  }

  const addDraft = (): number => {
    const rowId = nextRowId
    setDrafts((current) => [...current, blankDraft(rowId)])
    setFocusRowId(rowId)
    setNextRowId(rowId + 1)
    return rowId
  }

  const addProperty = (property: TagProperty): number => {
    const rowId = nextRowId
    setDrafts((current) => [...current, { ...draftsForNewSchema([property])[0]!, rowId }])
    setNextRowId(rowId + 1)
    return rowId
  }

  const removeDraft = (rowId: number): void => {
    const index = drafts.findIndex((row) => row.rowId === rowId)
    const draft = drafts[index]
    if (draft === undefined) {
      return
    }
    setDrafts((current) => current.filter((row) => row.rowId !== rowId))
    setRemoved({ draft, index })
  }

  const restoreRemovedDraft = (): number | null => {
    if (removed === null) {
      return null
    }
    const { draft, index } = removed
    setDrafts((current) => [...current.slice(0, index), draft, ...current.slice(index)])
    setRemoved(null)
    return draft.rowId
  }

  // One gesture seeds an empty schema with editable rows. Nothing is saved
  // yet, and the views strip lights up to show what the preset unlocked.
  const seedPreset = (preset: TagSchemaPreset): void => {
    const rows = draftsForNewSchema(preset.properties)
    setDrafts(rows)
    setNextRowId(rows.length)
    setFocusRowId(null)
    setRemoved(null)
  }

  const performSave = async (renames: PendingRename[], migrate: boolean): Promise<void> => {
    if (graph === null) {
      return
    }
    setSaving(true)
    try {
      await saveTagType(tag, schemaFromDrafts(drafts), graph.generation, {
        template,
        folder,
        icon,
        parents,
      })
      if (migrate) {
        await migratePropertyRenames(renames, graph.generation)
      }
      // Renamed, merged and deleted options carry their notes along (after a key move, so the
      // values are already under the key the definition now names).
      await migrateOptionRenames(
        tag,
        drafts
          .map((draft) => ({
            key: draft.key,
            renames: draftOptionChanges(draft),
          }))
          .filter((entry) => entry.renames.length > 0),
        graph.generation,
      )
      await queryClient.invalidateQueries({
        queryKey: tagTypeQueryKey(graph.root, tag),
      })
      onSaved()
    } catch (error) {
      toast.add({
        type: 'error',
        title: `Couldn't save the #${tag} type`,
        description: error instanceof Error ? error.message : String(error),
      })
      setSaving(false)
    }
  }

  const save = async (): Promise<void> => {
    if (graph === null || saving || hasInvalidRows) {
      return
    }
    // A changed key on a loaded row is a rename; when notes still carry the
    // old key, saving must not silently orphan their values: surface the
    // blast radius and let the user migrate (or explicitly not).
    const affecting = await planPropertyRenames(
      drafts
        .filter((draft) => draft.originalKey !== null && draft.originalKey !== draft.key)
        .map((draft) => ({ from: draft.originalKey!, to: draft.key })),
    )
    if (affecting.length > 0) {
      setPendingRenames(affecting)
      return
    }
    await performSave([], false)
  }

  const rebindTo = async (nextTag: string): Promise<boolean> => {
    if (graph === null || saving || hasInvalidRows || foldTag(nextTag) === foldTag(tag)) {
      return false
    }
    setSaving(true)
    try {
      // Never over another type's settings: binding onto a tag that already
      // has a definition would replace its fields with these (an empty list
      // when this tag has none), losing them.
      if ((await readTagDefinition(nextTag)).exists) {
        throw new Error(`#${foldTag(nextTag)} already has its own settings.`)
      }
      const extras = { template, folder, icon, parents }
      if (exists) {
        // Save the edits where they live, then carry the whole note (body,
        // views, comments) to the new path, refusing an occupied one.
        await saveTagType(tag, schemaFromDrafts(drafts), graph.generation, extras)
        await moveTagDefinition(tagDefinitionPath(tag), tagDefinitionPath(nextTag), {
          graph: graph.generation,
          index: indexGeneration,
        })
      } else {
        await saveTagType(nextTag, schemaFromDrafts(drafts), graph.generation, extras)
      }
      // The sidebar's types and every tag list read the index: refresh them all.
      await queryClient.invalidateQueries({ queryKey: [INDEX_QUERY_SCOPE, graph.root] })
      return true
    } catch (error) {
      toast.add({
        type: 'error',
        title: `Couldn't move the type to #${foldTag(nextTag)}`,
        description: error instanceof Error ? error.message : String(error),
      })
      return false
    } finally {
      setSaving(false)
    }
  }

  return {
    tag,
    rebindTo,
    loading,
    dirty,
    needsConversion,
    drafts,
    liveSchema,
    invalidNameRowIds,
    invalidKeyRowIds,
    hasInvalidRows,
    focusRowId,
    icon,
    setIcon,
    template,
    setTemplate,
    templates,
    folder,
    setFolder,
    parents,
    setParents,
    parentCandidates,
    updateDraft,
    moveDraft,
    moveDraftTo,
    addDraft,
    addProperty,
    removeDraft,
    removedDraft: removed?.draft ?? null,
    restoreRemovedDraft,
    seedPreset,
    saving,
    pendingRenames,
    cancelPendingRenames: () => setPendingRenames(null),
    save,
    performSave,
  }
}
