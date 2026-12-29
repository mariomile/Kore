// Finds tests that nobody runs though every run is green: xcodebuild says
// "TEST EXECUTE SUCCEEDED" after 0 tests. Read from the sources, without a Mac.
//
//   node scripts/check-native-tests.mjs
//
// A test both apps share runs on the Mac only when apps/macos-native/project.yml
// lists its file, and a name after `-only-testing:` counts only when it exists.
import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync, realpathSync } from 'node:fs'
import { basename, relative } from 'node:path'
import { pathToFileURL } from 'node:url'
import { filesOf, targetsIn } from './check-native-targets.mjs'
import { testClasses } from './native-ci-plan.mjs'

const APPS = ['apps/ios-native', 'apps/macos-native']
const SHARED = 'apps/native-core/Tests'
const NOT_ON_MAC = 'scripts/native-tests-not-on-mac.txt'

/**
 * What is wrong with where the shared test files run: `shared` are the names
 * that also run on Linux, `onMac` those the Mac's target compiles, `listed`
 * the ones known to stay off the Mac.
 */
export function offTheMac({ shared, onMac, listed }) {
  return [
    ...shared
      .filter((name) => !onMac.includes(name) && !listed.includes(name))
      .map(
        (name) =>
          `${name} never runs on the Mac: list it under KoreMacTests in apps/macos-native/project.yml, or in ${NOT_ON_MAC} if the Mac has nothing it tests`,
      ),
    ...listed
      .filter((name) => onMac.includes(name))
      .map((name) => `${name} runs on the Mac now: take it out of ${NOT_ON_MAC}`),
    ...listed
      .filter((name) => !shared.includes(name))
      .map((name) => `${name} is no shared test: take it out of ${NOT_ON_MAC}`),
  ]
}

/**
 * The names `text` gives xcodebuild that no test has. `targets` maps each test
 * target to its classes, and each class to its test methods.
 */
export function goneTests(text, targets) {
  const names = [...text.matchAll(/-(?:only|skip)-testing:(\w+)\/(\w+)(?:\/(\w+))?/g)]
  return names
    .filter(([, target, name, method]) => {
      const methods = targets[target]?.[name]
      return !methods || (method && !methods.includes(method))
    })
    .map(([asked]) => asked)
}

function main() {
  const targets = {}
  const files = {}
  for (const app of APPS) {
    for (const target of targetsIn(readFileSync(`${app}/project.yml`, 'utf8'))) {
      files[target.name] = filesOf(target, app).files
      targets[target.name] = Object.assign(
        {},
        ...files[target.name].map((file) => testClasses(readFileSync(file, 'utf8'))),
      )
    }
  }
  const phone = `${APPS[0]}/KoreNativeTests/`
  const shared = readdirSync(SHARED).filter((name) => {
    const path = `${SHARED}/${name}`
    return (
      name.endsWith('Tests.swift') &&
      existsSync(path) &&
      relative(realpathSync('.'), realpathSync(path)).startsWith(phone)
    )
  })
  const listed = readFileSync(NOT_ON_MAC, 'utf8')
    .split('\n')
    .filter((line) => line && !line.startsWith('#'))
  const asking = execFileSync(
    'git',
    ['ls-files', '.github/workflows', ...APPS.flatMap((app) => [`${app}/*.sh`, `${app}/*.py`])],
    { encoding: 'utf8' },
  )
  const found = [
    ...offTheMac({ shared, onMac: files.KoreMacTests.map((file) => basename(file)), listed }),
    ...asking
      .trim()
      .split('\n')
      .flatMap((path) =>
        goneTests(readFileSync(path, 'utf8'), targets).map(
          (name) =>
            `${path} asks for ${name}, which is no test: xcodebuild runs nothing and passes`,
        ),
      ),
  ]
  for (const fault of found) console.error(fault)
  if (found.length > 0) process.exit(1)
  console.log(
    `check-native-tests: ${shared.length} shared test files, ${listed.length} of them not on the Mac, and every test asked for exists.`,
  )
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) main()
