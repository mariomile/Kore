import {
  detectConflictMarkers,
  errorMessage,
  isAppError,
  isBlankListSkeleton,
  mergeNoteText,
  mergeNoteTextCleanly,
  upsertFrontmatter,
} from '@kore/core'
import { splitDoc } from './note-session-doc'
import { NoteSaveRetryError } from './note-save-retry-error'
import { frontmatterPatchToYaml, type FrontmatterPatch } from './note-session-frontmatter'
import { sameSnapshot } from './note-session-snapshot'
import { createPendingEditorRead, type EditorRead } from './note-session-editor-read'
import { createRepeatSpawner, createTaskCommits } from './note-session-tasks'
import type {
  NoteSession,
  NoteSessionOptions,
  NoteSessionSnapshot,
  NoteSessionStatus,
} from './note-session-types'

const DEFAULT_SAVE_DEBOUNCE_MS = 800

/** Create the document session for one note. See note-session.ts for semantics. */
export function createNoteSession(options: NoteSessionOptions): NoteSession {
  const { io, classify, onSnapshot, applyContent, onContent, reconcilePendingEditorInput } = options
  /** Mutable: a rename retargets the session in place (Plan 17). */
  let path = options.path
  const createIfMissing = options.createIfMissing ?? false
  const missingSeed = options.missingSeed
  const saveDebounceMs = options.saveDebounceMs ?? DEFAULT_SAVE_DEBOUNCE_MS

  // Snapshot state (surfaces via onSnapshot).
  let status: NoteSessionStatus = 'loading'
  let initialContent = ''
  let isProtected = false
  let dirty = false
  let missing = false
  /** The other side's version of a clash the user hasn't settled yet. */
  let conflict: string | null = null
  /** The version both sides of the parked clash started from. */
  let conflictBase = ''
  let error: string | null = null

  // Pipeline state (never surfaces).
  /** The **body** as of the last editor change (the editor never sees frontmatter). */
  let buffer = ''
  /** The exact frontmatter bytes (with delimiters), `''` when none. */
  let header = ''
  /** The full content most recently read from or written to disk. */
  let disk = ''
  let saveTimer: ReturnType<typeof setTimeout> | null = null
  /** Serializes writes so a flush can't interleave with a debounced save. */
  let saveChain: Promise<void> = Promise.resolve()
  /**
   * Content of the write currently in flight (set when dispatched, before the
   * write resolves). The watcher event for our own save can arrive before the
   * write settles and `disk` updates — matching against this prevents a false
   * conflict when the user kept typing during the save.
   */
  let inFlightWrite: string | null = null
  /** True while we push external content into the editor via `applyContent`. */
  let applyingContent = false
  /** True while the initial `load()` read is in flight. */
  let loading = false
  /** A watcher event arrived during the load; replay reconciliation after it. */
  let missedChange = false
  let disposed = false
  // Set by `discard` — tells `dispose` to skip its flush (the file is being
  // deleted, so rewriting it would recreate it).
  let discarded = false
  let adoptionRevision = 0
  /**
   * Orders disk reads. Each reconcile (and each `load`) takes the next number;
   * a read that settles after a newer one started is stale and is dropped.
   * Without it two close external changes (v2 then v3) could settle out of
   * order and leave the editor on v2 while v3 sits on disk, and the next
   * keystroke would write v2 back over v3.
   */
  let readSequence = 0
  /** The content last saved as a conflict copy, so a repeat close copies nothing. */
  let copiedContent: string | null = null

  let lastEmitted: NoteSessionSnapshot | null = null

  /**
   * The editor's latest change, not yet read into the buffer. Every entry
   * point that reads or replaces the buffer settles it first.
   */
  const pendingEdit = createPendingEditorRead((markdown) => editorChanged(markdown))
  const settleEditor = pendingEdit.settle

  function editorDirtied(read: EditorRead): void {
    if (applyingContent) {
      // Our own applyContent re-entering: read it now, while the flag still
      // marks it as not a user edit.
      const markdown = read()
      if (markdown !== null) {
        editorChanged(markdown)
      }
      return
    }
    pendingEdit.note(read)
    // Typing goes on, so a save already scheduled waits for it to pause, as
    // it did when every keystroke arrived serialized.
    if (saveTimer !== null) {
      scheduleSave()
    }
  }

  function emit(): void {
    if (disposed) {
      return
    }
    const next: NoteSessionSnapshot = {
      status,
      initialContent,
      header,
      protected: isProtected,
      dirty,
      missing,
      conflict,
      error,
    }
    if (sameSnapshot(lastEmitted, next)) {
      return
    }
    lastEmitted = next
    onSnapshot(next)
  }

  function save(): void {
    settleEditor()
    // A discarded session never writes: its file is being deleted, so any
    // save — including a teardown `flush()` (the pane unmounts via flush →
    // dispose) or an already-queued step — would recreate it. A parked
    // conflict does not pause saves: the other side's version waits in
    // memory until the user picks, so typing is never left unsaved.
    if (discarded || io.write === null || !dirty || isProtected) {
      return
    }
    const write = io.write
    // One write attempt. Every check re-runs at execution time, so the retry
    // below re-reads the disk and takes the freshest buffer like any save.
    const attempt = async (): Promise<void> => {
      // Re-check at execution time and take the freshest buffer — a queued
      // step can run behind a slow prior write, during which the user may
      // have reverted or kept typing, or the session may have been discarded
      // for a delete. (After dispose the buffer is frozen, so this same step
      // doubles as the final flush.)
      settleEditor()
      if (discarded || !dirty || isProtected) {
        return
      }
      // Compare before write: an external change the watcher hasn't
      // reported yet (iCloud replacing the file during the debounce, or
      // before the watcher started at launch) must not be overwritten by
      // this buffer, which was edited against an older version. Handle it
      // exactly like a reported change landing on unsaved edits.
      const unseen = await readUnseenExternalChange()
      if (unseen !== null) {
        if (!discarded) {
          settleEditor()
          mergeOrPark(unseen)
        }
        return
      }
      settleEditor()
      if (discarded || !dirty || isProtected) {
        return
      }
      const content = header + buffer
      inFlightWrite = content
      try {
        await write(path, content)
        disk = content
        dirty = header + buffer !== content
        missing = false // the landed write created the file if it was missing
        error = null // a previous save failure is resolved by this success
        emit()
        onContent?.(content, 'saved')
      } finally {
        inFlightWrite = null
      }
    }
    saveChain = saveChain
      .then(attempt)
      // A failed write is retried once in the same chain link, so a transient
      // failure (a file briefly locked by iCloud or another app) never leaves
      // the edit unsaved until the next keystroke, and `flush()` awaits it.
      .catch((cause: unknown) => {
        console.error('failed to save note, retrying once:', cause)
        return attempt()
      })
      .catch((cause: unknown) => {
        console.error('failed to save note:', cause)
        error = errorMessage(cause)
        emit()
      })
  }

  /**
   * The file's current bytes when they differ from the version this buffer
   * derives from (`disk`), else `null`. A missing or unreadable file is never
   * an external change here: the write creates or repairs it.
   */
  async function readUnseenExternalChange(): Promise<string | null> {
    let current: string
    try {
      current = await io.read(path)
    } catch {
      return null
    }
    if (missing && current === '') {
      return null
    }
    return current === disk ? null : current
  }

  function scheduleSave(): void {
    if (saveTimer !== null) {
      clearTimeout(saveTimer)
    }
    saveTimer = setTimeout(() => {
      saveTimer = null
      save()
    }, saveDebounceMs)
  }

  function cancelScheduledSave(): void {
    if (saveTimer !== null) {
      clearTimeout(saveTimer)
      saveTimer = null
    }
  }

  function flush(): Promise<void> {
    reconcilePendingEditorInput?.()
    cancelScheduledSave()
    save()
    // save() extended the chain synchronously (or left it settled when there
    // was nothing to do) — the chain as of now is exactly this flush's write.
    return saveChain
  }

  /**
   * A closing note can't wait for the user to settle a parked clash: the note
   * itself keeps this device's version (saves never paused), so the other
   * side's version goes beside it as a conflict copy. Never blocks.
   */
  function preserveParkedConflict(): Promise<void> | undefined {
    settleEditor()
    const writeCopy = io.writeConflictCopy
    if (discarded || !writeCopy || isProtected || conflict === null) {
      return undefined
    }
    const content = conflict
    if (content === header + buffer || content === copiedContent) {
      return undefined
    }
    copiedContent = content
    return writeCopy(path, content).catch((cause: unknown) => {
      console.error('failed to save conflict copy:', cause)
      copiedContent = null
      error = errorMessage(cause)
      emit()
    })
  }

  function flushOnClose(): Promise<void> {
    void flush()
    // After the final save step, not beside it: that step can itself park a
    // conflict (an external change it found on disk before writing), and the
    // buffer must then still reach a conflict copy.
    saveChain = saveChain.then(() => preserveParkedConflict())
    return saveChain
  }

  function editorChanged(markdown: string): void {
    // A serialized change supersedes any unread one: it is the newer document.
    pendingEdit.drop()
    if (applyingContent) {
      // This change is our own applyContent pushing disk content, not a user
      // edit. The editor's serialization may normalize (trailing newline, loose
      // lists) and differ from the disk bytes — that must not dirty the buffer
      // or schedule a save, or a reload would rewrite a file the user never
      // touched. Track the serialized form; dirtiness resumes with the next
      // real edit. Tasks-view toggles also land here via applyToEditor; they
      // spawn in `toggleTask`, so suppressing this path avoids a double spawn.
      buffer = markdown
      return
    }
    const previous = buffer
    buffer = markdown
    dirty = header + markdown !== disk
    if (missing && isBlankListSkeleton(markdown)) {
      // A still-unwritten note cleared back to nothing (e.g. the seeded
      // empty-title template deleted wholesale) stays unwritten: creating an
      // empty file would break the lazy no-litter contract. That includes a
      // touched seed bullet, which serializes to `-` (or `- -` once
      // Tab-indented) rather than to nothing. Dirtiness — and the file's
      // birth — resume with the next real content.
      dirty = false
    }
    emit()
    if (dirty) {
      scheduleSave()
    }
    enqueueRepeatSpawns(previous, markdown)
  }

  /** Apply external content to the live editor without entering the save path. */
  function applyToEditor(content: string): void {
    applyingContent = true
    try {
      // The editor dispatches synchronously, so its change handler runs (and is
      // suppressed) within this call.
      applyContent(content)
    } finally {
      applyingContent = false
    }
  }

  /** Adopt `content` as the new clean document state, re-gating protection. */
  function adoptCleanContent(content: string): void {
    adoptionRevision += 1
    const doc = splitDoc(content)
    header = doc.header
    buffer = doc.body
    disk = content
    status = 'ready'
    error = null
    dirty = false
    missing = false // external content means the file exists on disk now
    // Re-gate: the content may have introduced (or removed) syntax the editor
    // can't round-trip. When protection flips the pane remounts via
    // initialContent; otherwise reload the live editor in place.
    const unsafe = detectConflictMarkers(content) || classify(doc.body) === 'lossy'
    const flipped = unsafe !== isProtected
    isProtected = unsafe
    initialContent = unsafe ? content : doc.body
    emit()
    // While protected there is no live editor mounted (the pane shows the
    // read-only view), and unsafe content must never enter one regardless.
    if (!flipped && !unsafe) {
      applyToEditor(doc.body)
    }
    onContent?.(content, 'external')
  }

  /**
   * Re-read the note and reconcile the buffer with what's on disk (the
   * external-change path).
   */
  async function reconcileFromDisk(): Promise<void> {
    readSequence += 1
    const sequence = readSequence
    let content: string
    try {
      content = await io.read(path)
    } catch {
      return // deleted/unreadable between event and read; nothing to reconcile
    }
    if (disposed || sequence !== readSequence) {
      return // a newer read (reconcile or load) owns the outcome
    }
    // Unsaved typing must count as dirty below, or the reload would replace it.
    settleEditor()
    if (content === disk || content === inFlightWrite) {
      // Nothing to reconcile (stale, or an echo of our own possibly
      // still-settling save) — but a successful read of a previously-missing
      // note means the file exists now (e.g. another device wrote the seed
      // verbatim), so record that transition before skipping.
      if (missing) {
        missing = false
        emit()
      }
      return
    }
    if (dirty || conflict !== null) {
      mergeOrPark(content)
      return
    }
    adoptCleanContent(content)
  }

  /**
   * An external change landed on unsaved edits. When the two touch different
   * lines both land in the editor, with no question asked. A real clash (the
   * same lines changed two ways) parks the other side's version for the user
   * to settle, while this device's version keeps saving over it.
   */
  function mergeOrPark(external: string): void {
    const ours = header + buffer
    // With a clash already parked, a newer version from elsewhere replaces
    // the parked one: the user is choosing against the latest of theirs.
    const merged = conflict === null ? mergeNoteTextCleanly(disk, ours, external) : null
    if (merged !== null && adoptMerged(merged, external)) {
      return
    }
    if (conflict === null) {
      conflictBase = disk
    }
    conflict = external
    disk = external // the file now holds theirs: the next save writes over it
    dirty = ours !== disk
    emit()
    if (dirty) {
      scheduleSave()
    }
  }

  /**
   * Show `merged` in the live editor, with `onDisk` as the file it will be
   * saved over. False when the merge can't go into a live editor (it would
   * lose what the editor can't model), so the caller parks it instead.
   */
  function adoptMerged(merged: string, onDisk: string): boolean {
    const doc = splitDoc(merged)
    if (detectConflictMarkers(merged) || classify(doc.body) === 'lossy') {
      return false
    }
    adoptionRevision += 1
    disk = onDisk
    missing = false
    showDocument(doc)
    dirty = header + buffer !== disk
    emit()
    onContent?.(onDisk, 'external')
    if (dirty) {
      scheduleSave()
    }
    return true
  }

  /** Put `doc` in the buffer and the live editor (the dirty flag is the caller's). */
  function showDocument(doc: { header: string; body: string }): void {
    header = doc.header
    if (doc.body !== buffer) {
      buffer = doc.body // the editor's replacement is silent: no change echo
      applyToEditor(doc.body)
    }
  }

  /** The initial read; with `createIfMissing`, a missing file is an empty note. */
  async function readInitial(): Promise<{
    content: string
    fileMissing: boolean
  }> {
    try {
      return { content: await io.read(path), fileMissing: false }
    } catch (cause) {
      if (createIfMissing && isAppError(cause) && cause.kind === 'notFound') {
        return { content: '', fileMissing: true } // lazy note: created by the first save
      }
      throw cause
    }
  }

  function load(): void {
    // Supersede any reconcile still in flight: its read predates this load.
    readSequence += 1
    loading = true
    missedChange = false
    status = 'loading'
    conflict = null
    conflictBase = ''
    error = null
    emit()
    void (async () => {
      try {
        const { content, fileMissing } = await readInitial()
        if (disposed) {
          return
        }
        // A missing note adopts the seed as its clean baseline: the editor
        // shows the template, but disk-comparison sees no difference, so
        // nothing is written until a real edit (the lazy no-litter contract).
        const adopted = fileMissing && missingSeed !== undefined ? missingSeed : content
        adoptionRevision += 1
        const doc = splitDoc(adopted)
        header = doc.header
        buffer = doc.body
        disk = adopted
        dirty = false
        missing = fileMissing
        // The data-loss gate: a note the editor can't reproduce opens read-only.
        // Conflict markers need their own check: the round trip mangles them
        // but still classifies `normalizing` (meowdown 0.65.3).
        isProtected = detectConflictMarkers(adopted) || classify(doc.body) === 'lossy'
        initialContent = isProtected ? adopted : doc.body
        status = 'ready'
        emit()
        // The real disk content, not the seed: the rename tracker must
        // baseline untitled so the first authored title is a birth.
        onContent?.(content, 'load')
      } catch (cause) {
        if (!disposed) {
          error = errorMessage(cause)
          status = 'error'
          emit()
        }
      } finally {
        if (!disposed) {
          loading = false
          // A change event during the load was deferred (reconciling mid-load
          // could be overwritten by this load's older read committing later);
          // replay it now against the committed state.
          if (missedChange) {
            missedChange = false
            void reconcileFromDisk()
          }
        }
      }
    })()
  }

  function externalChanged(): void {
    if (disposed) {
      return
    }
    if (loading) {
      missedChange = true // deferred; replayed when the load commits
      return
    }
    void reconcileFromDisk()
  }

  function keepMine(): void {
    settleEditor()
    // Mine has been saving over the parked version all along: dropping the
    // parked version is the whole decision. Rewrite in case the file still
    // holds theirs (the save may be waiting on its debounce).
    conflict = null
    dirty = header + buffer !== disk
    emit()
    void flush()
  }

  function loadTheirs(): void {
    settleEditor()
    if (conflict === null) {
      return
    }
    const content = conflict
    conflict = null
    cancelScheduledSave()
    // Mine may already be on disk: put theirs back. Queued behind any save
    // in flight, which sees a clean buffer after the adoption below and
    // skips; the watcher's echo then matches `disk` and is a no-op.
    if (io.write !== null && !discarded) {
      const write = io.write
      saveChain = saveChain
        .then(() => write(path, content))
        .catch((cause: unknown) => {
          console.error('failed to restore their version:', cause)
          error = errorMessage(cause)
          emit()
        })
    }
    // Same re-gating as the clean-reload path: never load lossy content into a
    // live editor whose next save would drop what it can't model.
    adoptCleanContent(content)
  }

  function keepBoth(): void {
    settleEditor()
    if (conflict === null) {
      return
    }
    const ours = header + buffer
    // On a clash the merge keeps both versions of the lines, mine first.
    const merged = mergeNoteText(conflictBase, ours, conflict, 'ours') ?? ours
    conflict = null
    showDocument(splitDoc(merged))
    dirty = header + buffer !== disk
    emit()
    void flush()
  }

  function updateFrontmatter(patch: FrontmatterPatch): boolean {
    if (disposed || isProtected || status !== 'ready') {
      return false
    }
    settleEditor()
    // The patch only touches the frontmatter, so the buffer still ends the
    // document: the header is whatever now precedes it. Re-splitting instead
    // would let the header absorb blank lines the buffer still holds.
    const patched = upsertFrontmatter(header + buffer, frontmatterPatchToYaml(patch))
    header = patched.endsWith(buffer)
      ? patched.slice(0, patched.length - buffer.length)
      : splitDoc(patched).header
    dirty = header + buffer !== disk
    emit()
    if (dirty) {
      scheduleSave()
    }
    return true
  }

  async function commitFrontmatter(patch: FrontmatterPatch): Promise<boolean> {
    // No write channel (no graph generation yet) means the patch can't land —
    // say so, rather than riding `updateFrontmatter`'s in-memory success while
    // `save()` silently no-ops. A `true` here would let publish/pin/private
    // skip their disk fallback and treat an unwritten flag as persisted.
    if (io.write === null) {
      return false
    }
    if (!updateFrontmatter(patch)) {
      return false
    }
    // A parked version gets the patch too, so picking theirs keeps it.
    if (conflict !== null) {
      conflict = upsertFrontmatter(conflict, frontmatterPatchToYaml(patch))
      emit()
    }
    const shouldPersist = dirty
    await flush()
    if (shouldPersist && error !== null) {
      throw new Error(error)
    }
    return true
  }

  /**
   * Apply an out-of-editor body edit (the Tasks view's toggle / edit / delete,
   * the suggested-contact card's append) transactionally:
   * `transform` rewrites the live document — header plus the unsaved buffer, so
   * concurrent editor edits survive — then we land it now so the Tasks view
   * refreshes promptly. Returns false when the session can't safely take a body
   * edit (no write channel, disposed, protected/read-only, still loading, or a
   * parked conflict) so the caller refuses rather than clobber the buffer via disk.
   * `transform` runs before any mutation, so a `TaskStaleError` (the marker can't
   * be located) propagates with nothing changed. A failed flush reverts the
   * transform only if the document has not changed again; newer edits stay
   * dirty with the save error visible so they can be retried without data loss.
   */
  async function commitBodyEdit(transform: (full: string) => string): Promise<boolean> {
    if (io.write === null || disposed || isProtected || status !== 'ready' || conflict !== null) {
      return false
    }
    // The transform runs on the live document and then replaces the editor's,
    // so typing the session hasn't read yet must be in it.
    settleEditor()
    const previousHeader = header
    const previousBuffer = buffer
    const doc = splitDoc(transform(header + buffer))
    header = doc.header
    buffer = doc.body
    applyToEditor(doc.body) // the open editor shows the edited line
    const transformedContent = header + buffer
    dirty = header + buffer !== disk
    // A no-op edit (transform changed nothing) writes nothing, so a *prior*
    // surfaced save error must not be mistaken for this edit's failure.
    const shouldPersist = dirty
    emit()
    await flush()
    // `flush()` resolves even when the write failed (captured in `error`, not
    // thrown). Never roll a newer edit back to the pre-transform snapshot.
    if (shouldPersist && error !== null) {
      const message = error
      settleEditor()
      if (header + buffer === transformedContent) {
        header = previousHeader
        buffer = previousBuffer
        applyToEditor(previousBuffer)
        dirty = header + buffer !== disk
        error = null
        emit()
      } else {
        const retainedRevision = adoptionRevision
        throw new NoteSaveRetryError(message, async () => {
          if (adoptionRevision === retainedRevision && !dirty && error === null) {
            return // autosave or the final close flush already persisted this edit
          }
          if (
            disposed ||
            isProtected ||
            status !== 'ready' ||
            conflict !== null ||
            adoptionRevision !== retainedRevision
          ) {
            throw new Error('The note changed or closed. Review its contents before saving.')
          }
          await flush()
          if (error !== null) {
            throw new Error(error)
          }
          if (adoptionRevision !== retainedRevision || conflict !== null || discarded) {
            throw new Error('The note changed before the edit could be saved. Review its contents.')
          }
        })
      }
      throw new Error(message)
    }
    return true
  }

  const taskCommits = createTaskCommits(commitBodyEdit)
  const enqueueRepeatSpawns = createRepeatSpawner(taskCommits.commitBodyAppend)

  function dispose(): void {
    // A discarded session must not write: its file is being deleted, and a
    // flush would recreate it. Otherwise flush first — the queued save step
    // reads the (now frozen) buffer, so pending edits persist to this
    // session's path even after the UI moves on.
    if (!discarded) {
      void flushOnClose()
    }
    disposed = true
  }

  function discard(): void {
    cancelScheduledSave()
    pendingEdit.drop()
    discarded = true
    disposed = true
  }

  return {
    get path() {
      return path
    },
    retarget: (to: string) => {
      path = to
    },
    load,
    editorChanged,
    editorDirtied,
    settleEditor,
    externalChanged,
    flush,
    flushOnClose,
    keepMine,
    loadTheirs,
    keepBoth,
    content: () => {
      settleEditor()
      return header + buffer
    },
    liveContent: () => {
      settleEditor()
      return status === 'ready' ? header + buffer : null
    },
    isDirty: () => {
      settleEditor()
      return dirty
    },
    updateFrontmatter,
    commitFrontmatter,
    ...taskCommits,
    commitBodyTransform: commitBodyEdit,
    dispose,
    discard,
  }
}
