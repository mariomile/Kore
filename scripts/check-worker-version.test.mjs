import assert from 'node:assert/strict'
import { test } from 'node:test'
import { versionFault } from './check-worker-version.mjs'

const published = { version: '0.19.0', worker: 'old code' }

test('the published Worker, built again, can ship', () => {
  assert.equal(versionFault({ ...published }, published), null)
})

test('changed code under a new number can ship', () => {
  assert.equal(versionFault({ version: '0.19.1', worker: 'new code' }, published), null)
})

test('0.20 is newer than 0.19, 0.9 is not', () => {
  assert.equal(versionFault({ version: '0.20.0', worker: 'new code' }, published), null)
  assert.match(versionFault({ version: '0.9.0', worker: 'new code' }, published), /not newer/)
})

test('changed code under the published number is refused', () => {
  assert.match(versionFault({ ...published, worker: 'new code' }, published), /not newer/)
})
