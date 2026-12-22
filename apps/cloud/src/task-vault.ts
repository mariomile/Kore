import type { TaskEdit, TaskVault } from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { newNoteSource } from './edits'
import { createNote, logWrite, resolveNote, rewrite } from './note-writes'
import type { NoteStore } from './store'

/** The note for tasks that belong to no project. */
const TASKS_NOTE = 'Tasks'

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
      const path = await createNote(store, { title: TASKS_NOTE, source }, caller)
      return { path, title: TASKS_NOTE, daily: null, source }
    },
    edit: async (path, edit) => {
      let done: TaskEdit | undefined
      const note = await rewrite(
        store,
        path,
        (source) => {
          done = edit(source)
          return done.source
        },
        caller,
      )
      if (done !== undefined) {
        const { before: oldText, after: newText } = done
        await logWrite(
          store,
          { kind: 'edit', path: note.path, title: note.title, oldText, newText },
          caller,
        )
      }
    },
  }
}
