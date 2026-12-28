import { describe, expect, it } from 'vitest'
import type { OpenTask } from './queries'
import {
  countTasksByView,
  groupTasksForView,
  isFolderNotePath,
  linkedProjectsByTask,
  projectForNote,
  projectForTask,
  taskLocationKey,
  taskViewsFor,
} from './task-views'
import { subtaskDepths } from './group-tasks'

const TODAY = '2026-11-08'

function task(overrides: Partial<OpenTask> = {}): OpenTask {
  return {
    notePath: 'notes/n.md',
    markerOffset: 0,
    raw: '[ ] do it',
    checked: false,
    text: 'do it',
    breadcrumbs: [],
    noteTitle: 'N',
    dueDate: null,
    dueTime: null,
    section: null,
    dailyDate: null,
    isPinned: false,
    pinnedOrder: null,
    updatedAt: 0,
    ...overrides,
  }
}

const overdue = task({
  markerOffset: 1,
  dueDate: '2026-11-01',
  dailyDate: '2026-10-30',
  notePath: 'daily/2026-10-30.md',
})
const dueToday = task({
  markerOffset: 2,
  dueDate: TODAY,
  notePath: 'Projects/Kore/Plan.md',
  noteTitle: 'Plan',
})
const jottedToday = task({ markerOffset: 3, dailyDate: TODAY, notePath: `daily/${TODAY}.md` })
const staleCapture = task({
  markerOffset: 4,
  dailyDate: '2026-11-05',
  notePath: 'daily/2026-11-05.md',
})
const tomorrow = task({ markerOffset: 5, dueDate: '2026-11-09' })
const farOff = task({ markerOffset: 6, dueDate: '2026-12-25' })
const undated = task({ markerOffset: 7, notePath: 'Projects/Kore/Kore.md', noteTitle: 'Kore' })

const ALL = [overdue, dueToday, jottedToday, staleCapture, tomorrow, farOff, undated]

describe('taskViewsFor', () => {
  it('places every task in the Todoist views', () => {
    expect(taskViewsFor(overdue, TODAY)).toEqual(['today'])
    expect(taskViewsFor(dueToday, TODAY)).toEqual(['today', 'projects'])
    expect(taskViewsFor(jottedToday, TODAY)).toEqual(['today'])
    expect(taskViewsFor(staleCapture, TODAY)).toEqual(['inbox'])
    expect(taskViewsFor(tomorrow, TODAY)).toEqual(['upcoming', 'projects'])
    expect(taskViewsFor(undated, TODAY)).toEqual(['projects'])
  })
})

describe('groupTasksForView', () => {
  it('Today: overdue first, then today', () => {
    const groups = groupTasksForView('today', ALL, TODAY)
    expect(
      groups.map((group) => [group.kind, group.tasks.map((entry) => entry.markerOffset)]),
    ).toEqual([
      ['overdue', [1]],
      ['today', [2, 3]],
    ])
  })

  it('Upcoming: seven day columns, empty ones included, then Later', () => {
    const groups = groupTasksForView('upcoming', ALL, TODAY)
    expect(groups).toHaveLength(8)
    expect(groups[0]).toMatchObject({ kind: 'day', date: '2026-11-09' })
    expect(groups[0]!.tasks.map((entry) => entry.markerOffset)).toEqual([5])
    expect(groups[1]!.tasks).toEqual([])
    expect(groups[7]).toMatchObject({ kind: 'later' })
    expect(groups[7]!.tasks.map((entry) => entry.markerOffset)).toEqual([6])
  })

  it('Inbox: bare tasks left in past dailies', () => {
    const groups = groupTasksForView('inbox', ALL, TODAY)
    expect(groups.map((group) => group.tasks.map((entry) => entry.markerOffset))).toEqual([[4]])
  })

  it('Projects: notes under a folder note gather under it', () => {
    const groups = groupTasksForView('projects', ALL, TODAY, new Set(['Projects/Kore/Kore.md']))
    const kore = groups.find((group) => group.notePath === 'Projects/Kore/Kore.md')
    expect(kore?.label).toBe('Kore')
    expect(kore?.tasks.map((entry) => entry.markerOffset).sort()).toEqual([2, 7])
  })

  it('counts each view', () => {
    expect(countTasksByView(ALL, TODAY)).toEqual({
      today: 3,
      upcoming: 2,
      inbox: 1,
      projects: 4,
      all: 7,
    })
  })
})

describe('projects', () => {
  it('recognizes folder notes and falls back to the note itself', () => {
    expect(isFolderNotePath('Active/Projects/Kore/Kore.md')).toBe(true)
    expect(isFolderNotePath('notes/Kore.md')).toBe(false)
    const folders = new Set(['Active/Projects/Kore/Kore.md'])
    expect(projectForNote('Active/Projects/Kore/specs/Tasks.md', 'Tasks', folders)).toEqual({
      path: 'Active/Projects/Kore/Kore.md',
      title: 'Kore',
    })
    expect(projectForNote('notes/Loose.md', 'Loose', folders)).toEqual({
      path: 'notes/Loose.md',
      title: 'Loose',
    })
  })
})

describe('tasks linked to a project', () => {
  const FOLDERS = new Set([
    'Active/Projects/DawnRiver/DawnRiver.md',
    'Active/Projects/Kore/Kore.md',
  ])
  const fromDaily = task({
    notePath: 'Journal/Daily/09-11-2026.md',
    markerOffset: 10,
    dailyDate: '2026-11-09',
    text: 'mandare la proposta ad Andrea DawnRiver',
  })
  const fromMeeting = task({
    notePath: 'CRM/People/Andrea.md',
    noteTitle: 'Andrea',
    markerOffset: 11,
  })
  const insideKore = task({
    notePath: 'Active/Projects/Kore/specs/Tasks.md',
    noteTitle: 'Tasks',
    markerOffset: 12,
  })

  it('maps each task line to the first project it links, and only to projects', () => {
    const linked = linkedProjectsByTask(
      [
        // A person note is not a project: the next link on the line wins.
        { notePath: fromDaily.notePath, markerOffset: 10, targetPath: 'CRM/People/Andrea.md' },
        {
          notePath: fromDaily.notePath,
          markerOffset: 10,
          targetPath: 'Active/Projects/DawnRiver/DawnRiver.md',
        },
        {
          notePath: fromDaily.notePath,
          markerOffset: 10,
          targetPath: 'Active/Projects/Kore/Kore.md',
        },
        // A note under a project's folder counts as that project.
        {
          notePath: fromMeeting.notePath,
          markerOffset: 11,
          targetPath: 'Active/Projects/Kore/specs/Tasks.md',
        },
      ],
      FOLDERS,
    )
    expect(linked.get(taskLocationKey(fromDaily))?.title).toBe('DawnRiver')
    expect(linked.get(taskLocationKey(fromMeeting))?.title).toBe('Kore')
    expect(linked.size).toBe(2)
  })

  it('a written-in project beats a linked one; a linked project beats a loose note', () => {
    const river = { path: 'Active/Projects/DawnRiver/DawnRiver.md', title: 'DawnRiver' }
    const linked = new Map([
      [taskLocationKey(fromDaily), river],
      [taskLocationKey(fromMeeting), river],
      [taskLocationKey(insideKore), river],
    ])
    expect(projectForTask(fromDaily, FOLDERS, linked)).toEqual(river)
    expect(projectForTask(fromMeeting, FOLDERS, linked)).toEqual(river)
    expect(projectForTask(insideKore, FOLDERS, linked)?.title).toBe('Kore')
    expect(projectForTask(fromDaily, FOLDERS)).toBeNull()
    expect(projectForTask(fromMeeting, FOLDERS)?.title).toBe('Andrea')
  })

  it("shows a linked daily task under its project, after the project's own tasks", () => {
    const river = { path: 'Active/Projects/DawnRiver/DawnRiver.md', title: 'DawnRiver' }
    const own = task({
      notePath: 'Active/Projects/DawnRiver/DawnRiver.md',
      noteTitle: 'DawnRiver',
      markerOffset: 20,
    })
    const linked = new Map([[taskLocationKey(fromDaily), river]])
    expect(taskViewsFor(fromDaily, TODAY, true)).toEqual(['upcoming', 'projects'])
    const groups = groupTasksForView('projects', [fromDaily, own], TODAY, FOLDERS, linked)
    expect(groups).toHaveLength(1)
    expect(groups[0]!.label).toBe('DawnRiver')
    expect(groups[0]!.tasks).toEqual([own, fromDaily])
    expect(countTasksByView([fromDaily, own], TODAY, linked).projects).toBe(2)
    expect(countTasksByView([fromDaily, own], TODAY).projects).toBe(1)
  })
})

describe('project sections and subtasks', () => {
  const FOLDERS = new Set(['P/DawnRiver/DawnRiver.md'])
  const inNote = (
    markerOffset: number,
    text: string,
    section: string | null,
    breadcrumbs: string[] = [],
  ) =>
    task({
      notePath: 'P/DawnRiver/DawnRiver.md',
      noteTitle: 'DawnRiver',
      markerOffset,
      text,
      section,
      breadcrumbs,
    })

  it('lists a project by its headings, unsectioned and linked tasks first', () => {
    const top = inNote(1, 'top', null)
    const pricing = inNote(2, 'proposal', 'Pricing')
    const onboarding = inNote(3, 'welcome mail', 'Onboarding')
    const pricingLater = inNote(4, 'tiers', 'Pricing')
    const linked = task({
      notePath: 'daily/2026-11-09.md',
      dailyDate: '2026-11-09',
      markerOffset: 9,
      text: 'call Andrea',
      section: 'Tasks',
    })
    const river = { path: 'P/DawnRiver/DawnRiver.md', title: 'DawnRiver' }
    const [group] = groupTasksForView(
      'projects',
      [onboarding, pricingLater, linked, top, pricing],
      TODAY,
      FOLDERS,
      new Map([[taskLocationKey(linked), river]]),
    )
    expect(
      group!.sections!.map((section) => [section.label, section.tasks.map((t) => t.text)]),
    ).toEqual([
      [null, ['top', 'call Andrea']],
      ['Pricing', ['proposal', 'tiers']],
      ['Onboarding', ['welcome mail']],
    ])
    expect(group!.tasks.map((t) => t.text)).toEqual([
      'top',
      'call Andrea',
      'proposal',
      'tiers',
      'welcome mail',
    ])
  })

  it('nests a subtask under the parent task listed above it', () => {
    const parent = inNote(1, 'launch', null)
    const child = inNote(2, 'write copy', null, ['launch'])
    const grandchild = inNote(3, 'headline', null, ['launch', 'write copy'])
    const underBullet = inNote(4, 'loose', null, ['Notes'])
    expect(subtaskDepths([parent, child, grandchild, underBullet])).toEqual([0, 1, 2, 0])
    // The parent not shown (e.g. completed and hidden): no indent.
    expect(subtaskDepths([child])).toEqual([0])
  })
})
