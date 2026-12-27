import { noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import { TASKS_NOTE, type TaskEdit, type TaskVault } from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { newNoteSource } from './edits'
import { commitNote, resolveNote, rewrite } from './note-writes'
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
      // Null when another agent just made it, so its note is the one.
      await commitNote(store, { path, source, baseVersion: 0 }, caller, {
        kind: 'create',
        path,
        title: TASKS_NOTE,
      })
      return await resolveNote(store, path)
    },
    edit: async <Result>(path: string, edit: (source: string) => TaskEdit<Result>) => {
      const edits: TaskEdit<Result>[] = []
      await rewrite(
        store,
        path,
        (source) => {
          const next = edit(source)
          edits.push(next)
          return {
            source: next.source,
            change: { kind: 'edit', oldText: next.before, newText: next.after },
          }
        },
        caller,
      )
      // The last one is the one that was written; earlier ones lost a race.
      return edits.at(-1)!.result
    },
  }
}
