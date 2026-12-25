import assert from 'node:assert/strict'
import { test } from 'node:test'
import { directWrites } from './check-vault-writes.mjs'

test('a note written back by path is found, with its line', () => {
  const source = [
    'let text = try read(path)',
    'try next(text).write(to: url(for: path), atomically: true, encoding: .utf8)',
    'try data.write(to: store.vault.url(for: path), options: .atomic)',
  ].join('\n')
  assert.deepEqual(directWrites(source), [2, 3])
})

test('a write in its turn, one elsewhere and a comment pass', () => {
  const source = [
    'try vault.edit(path) { next($0) }',
    'try data.write(to: cache, options: .atomic)',
    '// text.write(to: vault.url(for: path)) is what this replaces',
  ].join('\n')
  assert.deepEqual(directWrites(source), [])
})

test('a change that never looks at what the file holds is found', () => {
  const source = [
    'try vault.change(note.path) { _ in source }',
    'try vault.change(path) { onDisk in next(onDisk) }',
    'try vault.change(path) { $0 == read ? source : nil }',
  ].join('\n')
  assert.deepEqual(directWrites(source), [1])
})
