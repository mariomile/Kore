import { noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import { TASKS_NOTE, type TaskEdit, type TaskVault } from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { newNoteSource } from './edits'
import { logWrite, resolveNote, rewrite } from './note-writes'
import type { NoteStore } from './store'

/** Kore Cloud's notes as the shared task tools read and write them, for one caller. */
export function taskVault(store: NoteStore, caller: Caller): TaskVault {
  return {
    openTaskNotes: async () => await store.withOpenTasks(),
    notesWithId: async (id) => await store.withBlockId(id),
    findNote: async (reference) => await resolveNote(store, reference),
    tasksNote: async () => {
      const existing = await store.byTitle(TASKS_NOTE)
      if (existing !== null) {
        return existing
      }
      const source = newNoteSource(TASKS_NOTE, '', [], {})
      const path = notePath(noteFileStemForTitle(TASKS_NOTE))
      const written = await store.write({
        path,
        source,
        baseVersion: 0,
        author: caller.agent,
        why: caller.why,
      })
      if (written.status === 'ok') {
        await logWrite(store, { kind: 'create', path, title: TASKS_NOTE }, caller)
      }
      // Refused: another agent just made it, so its note is the one.
      return await resolveNote(store, path)
    },
    edit: async <Result>(path: string, edit: (source: string) => TaskEdit<Result>) => {
      const edits: TaskEdit<Result>[] = []
      const note = await rewrite(
        store,
        path,
        (source) => {
          const next = edit(source)
          edits.push(next)
          return next.source
        },
        caller,
      )
      // The last one is the one that was written; earlier ones lost a race.
      const { before: oldText, after: newText, result } = edits.at(-1)!
      await logWrite(
        store,
        { kind: 'edit', path: note.path, title: note.title, oldText, newText },
        caller,
      )
      return result
    },
  }
}
