import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { faults, twins } from './check-native-targets.mjs'

const PROJECT = `name: Demo
targets:
  Demo:
    type: application
    sources:
      - path: App
      - path: Shared/Note.swift
settings: {}
`

/** What the check says of an app made of `files`. */
function faultsOf(files, project = PROJECT) {
  const root = mkdtempSync(join(tmpdir(), 'targets-'))
  try {
    for (const [name, text] of Object.entries({ 'project.yml': project, ...files })) {
      mkdirSync(dirname(join(root, name)), { recursive: true })
      writeFileSync(join(root, name), text)
    }
    return faults(join(root, 'project.yml'), [root]).map((fault) =>
      fault.replaceAll(`${root}/`, ''),
    )
  } finally {
    rmSync(root, { recursive: true })
  }
}

const WHOLE = { 'App/Page.swift': 'struct Page {}\n', 'Shared/Note.swift': 'struct Note {}\n' }

test('an app with each file once passes', () => {
  assert.deepEqual(faultsOf(WHOLE), [])
})

test('a listed path that is gone is found', () => {
  const [fault, ...rest] = faultsOf({ 'App/Page.swift': 'struct Page {}\n' })
  assert.match(fault, /Shared\/Note\.swift/)
  assert.deepEqual(rest, [])
})

test('a file listed twice is found', () => {
  const twice = PROJECT.replace(
    '      - path: Shared/Note.swift\n',
    '      - path: Shared/Note.swift\n      - path: App/Page.swift\n',
  )
  assert.match(faultsOf(WHOLE, twice).join('\n'), /App\/Page\.swift/)
})

test('two files of one name are found', () => {
  assert.match(
    faultsOf({ ...WHOLE, 'App/Note.swift': 'struct Other {}\n' }).join('\n'),
    /Note\.swift/,
  )
})

test('two types of one name are found', () => {
  assert.match(faultsOf({ ...WHOLE, 'App/More.swift': 'struct Note {}\n' }).join('\n'), /\bNote\b/)
})

test('a type whose file the target leaves out is found', () => {
  const files = {
    ...WHOLE,
    'App/Page.swift': 'struct Page { let glow: Glow }\n',
    'Other/Glow.swift': 'struct Glow {}\n',
  }
  assert.match(faultsOf(files).join('\n'), /needs Glow from Other\/Glow\.swift/)
})

test('a type named only inside a text is found too', () => {
  const files = {
    ...WHOLE,
    'App/Page.swift': 'struct Page { var name: String { "In \\(Glow.name(of: "a")) now" } }\n',
    'Other/Glow.swift': 'enum Glow {}\n',
  }
  assert.match(faultsOf(files).join('\n'), /needs Glow from Other\/Glow\.swift/)
})

test('a target whose sources this check cannot read is told, not passed', () => {
  assert.match(
    faultsOf(WHOLE, PROJECT.replace(/sources:[\s\S]*?settings/, 'sources: [App]\nsettings')).join(
      '\n',
    ),
    /no Swift file/,
  )
})

test('a member declared twice in one type is found, one in another type or in a function is not', () => {
  const once = [
    'struct Page {',
    '    var title = ""',
    '    func draw() {',
    '        let title = 1',
    '    }',
    '}',
    'struct Row {',
    '    var title = ""',
    '}',
  ].join('\n')
  assert.deepEqual(twins(once), [])
  assert.equal(
    twins(once.replace('    func draw() {', '    var title = "x"\n    func draw() {')).length,
    1,
  )
  assert.equal(
    twins(once.replace('    func draw() {', '    let title: String\n    func draw() {')).length,
    1,
  )
})
