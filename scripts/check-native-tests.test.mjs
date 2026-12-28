import assert from 'node:assert/strict'
import { test } from 'node:test'
import { goneTests, offTheMac } from './check-native-tests.mjs'

test('a shared test the Mac leaves out is found', () => {
  const [fault, ...rest] = offTheMac({
    shared: ['OldTests.swift', 'NewTests.swift', 'PhoneTests.swift'],
    onMac: ['OldTests.swift', 'WindowTests.swift'],
    listed: ['PhoneTests.swift'],
  })
  assert.match(fault, /^NewTests\.swift never runs on the Mac/)
  assert.deepEqual(rest, [])
})

test('the list of tests off the Mac names only those', () => {
  const found = offTheMac({
    shared: ['OldTests.swift'],
    onMac: ['OldTests.swift'],
    listed: ['OldTests.swift', 'GoneTests.swift'],
  })
  assert.match(found.join('\n'), /OldTests\.swift runs on the Mac now/)
  assert.match(found.join('\n'), /GoneTests\.swift is no shared test/)
})

test('a test asked for by a name nobody has is found', () => {
  const targets = { AppTests: { SaveTests: ['testSave'] } }
  const asked = String.raw`xcodebuild test -only-testing:AppTests/SaveTests \
    -skip-testing:AppTests/SaveTests/testSave -only-testing:"AppTests/$name" -only-testing:AppTests`
  assert.deepEqual(goneTests(asked, targets), [])
  assert.deepEqual(
    goneTests(
      '-only-testing:AppTests/SavingTests -only-testing:AppTests/SaveTests/testSaves',
      targets,
    ),
    ['-only-testing:AppTests/SavingTests', '-only-testing:AppTests/SaveTests/testSaves'],
  )
})
