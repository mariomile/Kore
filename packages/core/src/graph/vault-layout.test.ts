import { afterEach, describe, expect, it } from 'vitest'
import { titleFileStem } from '../markdown/slug'
import { resolveAttachmentSource, setAttachmentIndex } from './attachment-index'
import { isUntitledNotePath, untitledNotePath } from './create-note'
import { isKoreManagedNotePath } from './note-management'
import {
  collisionStem,
  dailyPath,
  dailyPathPattern,
  dateFromDailyPath,
  isDaily,
  isTemplatePath,
  notePath,
  noteFileStemForTitle,
  templatePath,
} from './paths'
import {
  DEFAULT_VAULT_LAYOUT,
  isVaultOwnLayout,
  onVaultLayoutChange,
  parseDailyFormat,
  setVaultLayout,
  vaultLayoutFromObsidian,
  vaultLayoutIndexKey,
} from './vault-layout'

afterEach(() => {
  setVaultLayout(DEFAULT_VAULT_LAYOUT)
  setAttachmentIndex(null)
})

const MARIOVERSE = vaultLayoutFromObsidian({
  dailyNotes: JSON.stringify({
    folder: 'Journal/Daily',
    format: 'DD-MM-YYYY',
    template: '_system/templates/Daily-Note',
  }),
  app: JSON.stringify({
    attachmentFolderPath: 'Resources/_attachments',
    newFileLocation: 'folder',
    newFileFolderPath: '_inbox',
  }),
  templates: JSON.stringify({ folder: '_system/templates', dateFormat: 'DD-MM-YYYY' }),
})

/** Kore's layout, in a vault that has Obsidian settings Kore couldn't use. */
const OBSIDIAN_DEFAULTS = { ...DEFAULT_VAULT_LAYOUT, obsidian: true }

describe('vaultLayoutFromObsidian', () => {
  it('adopts the daily-notes folder and format and the attachment folder', () => {
    expect(MARIOVERSE).toEqual({
      dailyFolder: 'Journal/Daily',
      dailyFormat: 'DD-MM-YYYY',
      dailyTemplate: '_system/templates/Daily-Note.md',
      attachmentFolder: 'Resources/_attachments',
      newNoteFolder: '_inbox',
      noteFileNames: 'title',
      templatesFolder: '_system/templates',
      templateDateFormat: 'DD-MM-YYYY',
      templateTimeFormat: 'HH:mm',
      obsidian: true,
      dailySource: 'obsidian',
    })
  })

  it('takes the templates folder from Templater when the core plugin names none', () => {
    const templater = JSON.stringify({ templates_folder: '_system/templates' })
    expect(
      vaultLayoutFromObsidian({ dailyNotes: null, app: null, templater }).templatesFolder,
    ).toBe('_system/templates')
    expect(
      vaultLayoutFromObsidian({
        dailyNotes: null,
        app: null,
        templates: '{"folder":"Templates"}',
        templater,
      }).templatesFolder,
    ).toBe('Templates')
  })

  it('never makes the vault root the templates folder', () => {
    expect(
      vaultLayoutFromObsidian({ dailyNotes: null, app: null, templates: '{"folder":"/"}' }),
    ).toMatchObject({ templatesFolder: 'templates', templateDateFormat: 'YYYY-MM-DD' })
  })

  it('keeps Kore’s layout without usable Obsidian settings', () => {
    expect(vaultLayoutFromObsidian({ dailyNotes: null, app: null })).toEqual(DEFAULT_VAULT_LAYOUT)
    expect(
      vaultLayoutFromObsidian({
        dailyNotes: '{not json',
        app: JSON.stringify({ attachmentFolderPath: './', newFileLocation: 'current' }),
      }),
    ).toEqual({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: 'title', obsidian: true })
    // A format that can't name one file per day, or an unsafe folder.
    expect(
      vaultLayoutFromObsidian({ dailyNotes: JSON.stringify({ format: 'dddd' }), app: null }),
    ).toEqual(OBSIDIAN_DEFAULTS)
    expect(
      vaultLayoutFromObsidian({ dailyNotes: JSON.stringify({ folder: '../x' }), app: null }),
    ).toEqual(OBSIDIAN_DEFAULTS)
    // A format whose literals would climb out of the vault or into a hidden folder.
    for (const format of [
      '[../../tmp/]YYYY-MM-DD',
      'YYYY/../../MM/DD',
      '/YYYY-MM-DD',
      '[.hidden/]YYYY-MM-DD',
      String.raw`YYYY\MM\DD`,
    ]) {
      expect(
        vaultLayoutFromObsidian({ dailyNotes: JSON.stringify({ format }), app: null }),
      ).toEqual(OBSIDIAN_DEFAULTS)
    }
    expect(
      vaultLayoutFromObsidian({ dailyNotes: JSON.stringify({ format: 'YYYY/MM/DD' }), app: null }),
    ).toMatchObject({ dailyFolder: '', dailyFormat: 'YYYY/MM/DD' })
  })

  it('fills Obsidian’s own defaults for omitted keys (vault root, ISO)', () => {
    expect(vaultLayoutFromObsidian({ dailyNotes: '{}', app: null })).toMatchObject({
      dailyFolder: '',
      dailyFormat: 'YYYY-MM-DD',
    })
  })
})

describe('parseDailyFormat', () => {
  it('rejects tokens Kore cannot round-trip', () => {
    expect(parseDailyFormat('YYYY/MM/DD [Journal]')).not.toBeNull()
    expect(parseDailyFormat('YY-MM-DD')).toBeNull()
    expect(parseDailyFormat('gggg-[W]ww')).toBeNull()
    expect(parseDailyFormat('YYYY-MM-DD dd')).toBeNull()
    expect(parseDailyFormat('YYYY-MM')).toBeNull()
  })

  it('accepts names, ordinals and repeated fields', () => {
    expect(parseDailyFormat('YYYY-MMMM-DD')).not.toBeNull()
    expect(parseDailyFormat('YYYY/MM/YYYY-MM-DD')).not.toBeNull()
    expect(parseDailyFormat('dddd, MMMM Do YYYY')).not.toBeNull()
  })
})

describe('daily formats Obsidian vaults use', () => {
  const cases: readonly (readonly [format: string, date: string, file: string])[] = [
    ['YYYY/MM/YYYY-MM-DD', '2026-12-04', '2026/12/2026-12-04.md'],
    ['YYYY/MM-MMMM/YYYY-MM-DD-dddd', '2026-12-04', '2026/12-December/2026-12-04-Friday.md'],
    ['YYYY-MM-DD ddd', '2026-03-01', '2026-03-01 Sun.md'],
    ['MMM D, YYYY', '2026-09-07', 'Sep 7, 2026.md'],
    ['MMMM Do, YYYY', '2026-01-22', 'January 22nd, 2026.md'],
    ['MMMM Do, YYYY', '2026-01-11', 'January 11th, 2026.md'],
    ['YYYY_MM_DD', '2026-12-04', '2026_12_04.md'],
  ]

  it.each(cases)('%s names %s as %s and reads it back', (format, date, file) => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: 'Journal', dailyFormat: format })
    expect(dailyPath(date)).toBe(`Journal/${file}`)
    expect(dateFromDailyPath(`Journal/${file}`)).toBe(date)
  })

  it('refuses a path whose repeated fields or weekday disagree', () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: '', dailyFormat: 'YYYY/MM/YYYY-MM-DD' })
    expect(isDaily('2026/11/2026-12-04.md')).toBe(false)
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: '', dailyFormat: 'YYYY-MM-DD dddd' })
    expect(isDaily('2026-12-04 Monday.md')).toBe(false)
    expect(isDaily('2026-12-04 Friday.md')).toBe(true)
  })
})

describe('Periodic Notes', () => {
  const PERIODIC_0X = JSON.stringify({
    daily: { enabled: true, folder: 'Journal/Daily', format: 'YYYY/MM/YYYY-MM-DD' },
  })
  const CORE_DAILY = JSON.stringify({ folder: 'Old', format: 'DD-MM-YYYY' })

  it('drives the dailies when the plugin is enabled and its daily notes are on', () => {
    const layout = vaultLayoutFromObsidian({
      dailyNotes: CORE_DAILY,
      app: null,
      periodicNotes: PERIODIC_0X,
      communityPlugins: JSON.stringify(['calendar', 'periodic-notes']),
    })
    expect(layout.dailyFolder).toBe('Journal/Daily')
    expect(layout.dailyFormat).toBe('YYYY/MM/YYYY-MM-DD')
  })

  it('reads the active calendar set of the 1.x settings', () => {
    const layout = vaultLayoutFromObsidian({
      dailyNotes: null,
      app: null,
      periodicNotes: JSON.stringify({
        activeCalendarSet: 'Work',
        calendarSets: [
          { id: 'Default', day: { enabled: true, folder: 'Home', format: 'YYYY-MM-DD' } },
          {
            id: 'Work',
            day: { enabled: true, folder: 'Work', format: 'YYYY-MM-DD', templatePath: 'T/Day' },
          },
        ],
      }),
      communityPlugins: JSON.stringify(['periodic-notes']),
    })
    expect(layout.dailyFolder).toBe('Work')
    expect(layout.dailyTemplate).toBe('T/Day.md')
  })

  it('leaves the core plugin in charge when Periodic Notes is off', () => {
    const disabled = vaultLayoutFromObsidian({
      dailyNotes: CORE_DAILY,
      app: null,
      periodicNotes: PERIODIC_0X,
      communityPlugins: JSON.stringify(['calendar']),
    })
    expect(disabled.dailyFolder).toBe('Old')
    const dailyOff = vaultLayoutFromObsidian({
      dailyNotes: CORE_DAILY,
      app: null,
      periodicNotes: JSON.stringify({ daily: { enabled: false, folder: 'Journal' } }),
      communityPlugins: JSON.stringify(['periodic-notes']),
    })
    expect(dailyOff.dailyFolder).toBe('Old')
  })
})

describe('daily paths under an adopted layout', () => {
  it('builds and recognizes the vault’s own daily files', () => {
    setVaultLayout(MARIOVERSE)
    expect(dailyPath('2026-10-09')).toBe('Journal/Daily/09-10-2026.md')
    expect(dateFromDailyPath('Journal/Daily/09-10-2026.md')).toBe('2026-10-09')
    expect(isDaily('Journal/Daily/09-10-2026.md')).toBe(true)
    expect(isDaily('daily/2026-10-09.md')).toBe(false)
    expect(isDaily('Journal/Daily/Weekly review.md')).toBe(false)
    expect(dailyPathPattern()).toBe('Journal/Daily/DD-MM-YYYY.md')
    expect(vaultLayoutIndexKey()).toBe(
      'daily=Journal/Daily/DD-MM-YYYY;templates=_system/templates;files=title',
    )
  })

  it('treats the vault’s templates folder as templates', () => {
    setVaultLayout(MARIOVERSE)
    expect(isTemplatePath('_system/templates/Person.md')).toBe(true)
    expect(isTemplatePath('templates/person.md')).toBe(false)
    expect(templatePath('Meeting')).toBe('_system/templates/Meeting.md')
  })

  it('requires the exact spelling of unpadded formats', () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: '', dailyFormat: 'D.M.YYYY' })
    expect(dailyPath('2026-03-05')).toBe('5.3.2026.md')
    expect(dateFromDailyPath('5.3.2026.md')).toBe('2026-03-05')
    expect(dateFromDailyPath('05.03.2026.md')).toBeNull()
  })

  it('leaves Kore’s default index stamp unchanged', () => {
    expect(vaultLayoutIndexKey()).toBe('')
    expect(dailyPath('2026-10-09')).toBe('daily/2026-10-09.md')
  })
})

describe('resolveAttachmentSource', () => {
  it('finds bare and partial Obsidian embeds anywhere in the vault', () => {
    setVaultLayout(MARIOVERSE)
    setAttachmentIndex([
      'Resources/_attachments/Photo.png',
      'Knowledge/img/Photo.png',
      'Knowledge/img/2024/chart.png',
    ])
    expect(resolveAttachmentSource('photo.png')).toBe('Resources/_attachments/Photo.png')
    expect(resolveAttachmentSource('2024/chart.png')).toBe('Knowledge/img/2024/chart.png')
    expect(resolveAttachmentSource('Knowledge/img/Photo.png')).toBe('Knowledge/img/Photo.png')
    expect(resolveAttachmentSource('Resources/_attachments/my%20scan.pdf')).toBe(
      'Resources/_attachments/my scan.pdf',
    )
    // Not in the catalog yet: the attachment folder is the best guess.
    expect(resolveAttachmentSource('pasted.png')).toBe('Resources/_attachments/pasted.png')
  })

  it('refuses remote, note, and unsafe sources', () => {
    expect(resolveAttachmentSource('https://example.com/x.png')).toBeNull()
    expect(resolveAttachmentSource('notes/x.md')).toBeNull()
    expect(resolveAttachmentSource('assets/../secret.png')).toBeNull()
    expect(resolveAttachmentSource('x.png')).toBeNull()
    expect(resolveAttachmentSource('assets/x.png')).toBe('assets/x.png')
  })
})

describe('new notes under an adopted layout', () => {
  it('lands title-named notes in the vault’s new-note folder', () => {
    setVaultLayout(MARIOVERSE)
    expect(notePath(noteFileStemForTitle('Q3: plan / budget?'))).toBe('_inbox/Q3 plan budget.md')
    expect(collisionStem('Meeting Notes', 2)).toBe('Meeting Notes 2')
    const untitled = untitledNotePath()
    expect(untitled.startsWith('_inbox/')).toBe(true)
    expect(isUntitledNotePath(untitled)).toBe(true)
    expect(isKoreManagedNotePath('_inbox/Meeting Notes.md')).toBe(true)
    expect(isKoreManagedNotePath('notes/meeting-notes.md')).toBe(false)
  })

  it('keeps Kore’s slugs in Kore’s layout', () => {
    expect(notePath(noteFileStemForTitle('Meeting Notes'))).toBe('notes/meeting-notes.md')
    expect(collisionStem('meeting-notes', 2)).toBe('meeting-notes-2')
  })
})

describe('titleFileStem', () => {
  it('keeps the title, minus what a filename or wiki link cannot carry', () => {
    expect(titleFileStem('Meeting Notes')).toBe('Meeting Notes')
    expect(titleFileStem('[[Links]] #tag ^ref | x')).toBe('Links tag ref x')
    expect(titleFileStem('.hidden')).toBe('hidden')
    expect(titleFileStem('???')).toBe('Untitled')
    expect(titleFileStem('CON')).toBe('CON note')
  })
})

describe('publishing a vault layout', () => {
  afterEach(() => setVaultLayout(DEFAULT_VAULT_LAYOUT))

  it('counts only a layout from the vault’s own settings', () => {
    expect(isVaultOwnLayout(DEFAULT_VAULT_LAYOUT)).toBe(false)
    // Guessed from synced note files: not the vault's settings.
    expect(isVaultOwnLayout({ ...DEFAULT_VAULT_LAYOUT, dailySource: 'files' })).toBe(false)
    expect(isVaultOwnLayout({ ...DEFAULT_VAULT_LAYOUT, obsidian: true })).toBe(true)
    expect(isVaultOwnLayout({ ...DEFAULT_VAULT_LAYOUT, dailySource: 'custom' })).toBe(true)
  })

  it('tells listeners about every layout installed until they stop listening', () => {
    const heard: string[] = []
    const stop = onVaultLayoutChange((layout) => {
      heard.push(layout.newNoteFolder)
    })
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, newNoteFolder: 'Inbox' })
    stop()
    setVaultLayout(DEFAULT_VAULT_LAYOUT)
    expect(heard).toEqual(['Inbox'])
  })
})
