import { noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import {
  TASKS_NOTE,
  type TaskEdit,
  type TaskNote,
  type TaskVault,
} from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { newNoteSource } from './edits'
import { commitNote, resolveNoteToWrite, rewrite } from './note-writes'
import type { NoteStore } from './store'

/** Kore Cloud's notes as the shared task tools read and write them, for one caller. */
export function taskVault(store: NoteStore, caller: Caller): TaskVault {
  /** The Tasks note of a vault that has none, written with its first task. */
  let unwritten: TaskNote | null = null
  return {
    openTaskNotes: async () => await store.withOpenTasks(),
    notesWithId: async (id) => await store.withBlockId(id),
    findNote: async (reference) => await resolveNoteToWrite(store, reference),
    tasksNote: async () => {
      const existing = await store.byTitle(TASKS_NOTE)
      if (existing !== null) {
        return existing
      }
      unwritten = {
        path: notePath(noteFileStemForTitle(TASKS_NOTE)),
        title: TASKS_NOTE,
        daily: null,
        source: newNoteSource(TASKS_NOTE, '', [], {}),
      }
      return unwritten
    },
    edit: async <Result extends object>(
      path: string,
      edit: (source: string) => TaskEdit<Result>,
    ) => {
      if (unwritten?.path === path) {
        const { title } = unwritten
        const { source, result } = edit(unwritten.source)
        const record = { kind: 'create', path, title } as const
        if (await commitNote(store, { path, source, baseVersion: 0 }, caller, record, result)) {
          return result
        }
        // Another agent just made it, so its note is the one.
      }
      return await rewrite(
        store,
        { note: path },
        ({ source: current }) => {
          const { source, before, after, result } = edit(current)
          return { source, change: { kind: 'edit', oldText: before, newText: after }, result }
        },
        caller,
      )
    },
  }
}
