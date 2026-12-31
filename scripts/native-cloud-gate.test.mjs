// The parts of the iPhone's release gate that run in the cloud
// (apps/ios-native/scripts/gate-stages.sh and cloud-gate.py).
import assert from 'node:assert/strict'
import { execFile, execFileSync, spawnSync } from 'node:child_process'
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { promisify } from 'node:util'

const SCRIPTS = join(import.meta.dirname, '../apps/ios-native/scripts')
const WORKFLOW = join(import.meta.dirname, '../.github/workflows/ios-native-proto.yml')
const run = promisify(execFile)

/** What the shell prints for `code`, with the stages of the gates at hand. */
function stages(code, env = {}) {
  return execFileSync('sh', ['-euc', `. "${SCRIPTS}/gate-stages.sh"; ${code}`], {
    env: { ...process.env, ...env },
    encoding: 'utf8',
  })
}

/** What cloud-gate.py takes as passed on a commit whose jobs are `jobs`, one run each list. */
async function passed(jobs, { changed = false, otherCommit = false } = {}) {
  const repo = mkdtempSync(join(tmpdir(), 'cloud-gate-'))
  const git = (...args) =>
    execFileSync('git', ['-c', 'user.name=Kore', '-c', 'user.email=kore@example.com', ...args], {
      cwd: repo,
      encoding: 'utf8',
    }).trim()
  mkdirSync(join(repo, 'app'))
  cpSync(SCRIPTS, join(repo, 'app/scripts'), { recursive: true })
  git('init', '--quiet')
  git('add', '.')
  git('commit', '--quiet', '--no-gpg-sign', '--message', 'The code of a release')
  const sha = git('rev-parse', 'HEAD')
  if (changed) writeFileSync(join(repo, 'app/Late.swift'), '')

  const server = createServer((request, response) => {
    const id = /runs\/(\d+)\/jobs/.exec(request.url)?.[1]
    const asked = new URL(request.url, 'http://localhost').searchParams.get('head_sha')
    const head = otherCommit ? '0'.repeat(40) : asked
    response.end(
      JSON.stringify(
        id
          ? { jobs: jobs[id] }
          : { workflow_runs: jobs.map((_, index) => ({ id: index, head_sha: head })) },
      ),
    )
    if (asked) assert.equal(asked, sha)
  })
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  try {
    const { stdout } = await run(join(repo, 'app/scripts/cloud-gate.py'), {
      env: { ...process.env, GATE_API: `http://127.0.0.1:${server.address().port}` },
    })
    return stdout.split('\n').filter(Boolean)
  } finally {
    server.close()
    rmSync(repo, { recursive: true })
  }
}

const job = (name, conclusion = 'success') => ({ name, conclusion })

test('takes the green parts of every run on the commit, and nothing else', async () => {
  const found = await passed([
    [
      job('plan'),
      job('gate (units)'),
      job('gate (screens)', 'failure'),
      job('gate (flows)', 'cancelled'),
    ],
    [job('gate (flows)'), job('iphone (full, light)')],
  ])
  assert.deepEqual(found.toSorted(), ['flows', 'units'])
})

test('takes nothing when the code here is not the commit that passed', async () => {
  const green = [[job('gate (units)')]]
  assert.deepEqual(await passed(green, { changed: true }), [])
  assert.deepEqual(await passed(green, { otherCommit: true }), [])
})

test('refuses to go on while a part is still on its way', async () => {
  await assert.rejects(
    passed([[job('gate (units)'), job('gate (screens)', null)]]),
    /still on its way: screens/,
  )
})

test('a look with a skipped flow stays red however often the gate is started', () => {
  const repo = mkdtempSync(join(tmpdir(), 'e2e-gate-'))
  const app = join(repo, 'apps/ios-native')
  const bin = join(repo, 'bin')
  cpSync(SCRIPTS, join(app, 'scripts'), { recursive: true })
  for (const folder of [bin, join(app, 'KoreNativeUITests'), join(repo, 'scripts')])
    mkdirSync(folder)
  writeFileSync(
    join(app, 'KoreNativeUITests/EndToEndTests.swift'),
    '    func test01Writes() {\n    func test02Shares() {\n',
  )
  const tool = (path, body) => writeFileSync(path, `#!/bin/sh\n${body}\n`, { mode: 0o755 })
  tool(join(repo, 'scripts/heavy'), 'exec "$@"')
  tool(join(bin, 'xcodegen'), ':')
  tool(join(bin, 'xcrun'), ':')
  const passes = (name) =>
    `echo "Test Case '-[KoreNativeUITests.EndToEndTests ${name}]' passed (1 seconds)."`
  tool(
    join(bin, 'xcodebuild'),
    `case "$1" in -version) echo "Xcode 27.3"; exit ;; build-for-testing) exit ;; esac
     ${passes('test01Writes')}
     if [ "$TEST_RUNNER_KORE_SCHEME" = "$SKIPS" ]; then
       echo "Executed 2 tests, with 1 test skipped and 0 failures"
     else
       ${passes('test02Shares')}
       echo "Executed 2 tests, with 0 failures"
     fi`,
  )
  const git = (...args) => execFileSync('git', args, { cwd: repo })
  git('init', '--quiet')
  git('add', '.')
  git('-c', 'user.name=Kore', '-c', 'user.email=kore@example.com', 'commit', '-qm', 'Code')
  const gate = (env = {}) =>
    spawnSync('sh', [join(app, 'scripts/e2e-gate.sh')], {
      env: {
        ...process.env,
        PATH: `${bin}:${process.env.PATH}`,
        DEVELOPER_DIR: bin,
        TMPDIR: join(repo, 'tmp'),
        GATE_CLOUD: 'no',
        ...env,
      },
    }).status
  const stamped = () => existsSync(join(app, 'build-e2e.stamp'))
  writeFileSync(join(repo, '.git/info/exclude'), 'tmp/\nbuild-*\n')
  try {
    assert.equal(gate({ SKIPS: 'dark' }), 1)
    assert.equal(gate({ SKIPS: 'dark' }), 1)
    assert.equal(gate({ GATE_PART: 'flows' }), 0)
    assert.equal(stamped(), false)
    assert.equal(gate(), 0)
    assert.equal(stamped(), true)
  } finally {
    rmSync(repo, { recursive: true })
  }
})

test('the cloud has a job for every part but speed, and no part names a stage no gate runs', () => {
  const parts = JSON.parse(
    /inputs\.gate == 'all' && '([^']+)'/.exec(readFileSync(WORKFLOW, 'utf8'))[1],
  )
  assert.deepEqual(parts, ['units', 'screens', 'flows'])
  const gates = ['release-gate.sh', 'e2e-gate.sh'].map((name) =>
    readFileSync(join(SCRIPTS, name), 'utf8'),
  )
  const ran = gates.flatMap((gate) =>
    [...gate.matchAll(/end_stage (?:"([^"]+)"|(\w+))/g)].flatMap(([, quoted, plain]) => {
      const name = quoted ?? plain
      if (name === '$half') return /for half in (.+); do/.exec(gate)[1].split(' ')
      return name.includes('$scheme')
        ? ['light', 'dark'].map((look) => name.replace('$scheme', look))
        : [name]
    }),
  )
  const shared = [...parts, 'speed'].flatMap((part) =>
    stages(`part_stages ${part}`).trim().split('\n'),
  )
  assert.deepEqual(shared.toSorted(), ran.toSorted())
})

test('a part has nothing to do for the stages of the others', () => {
  const work = mkdtempSync(join(tmpdir(), 'gate-part-'))
  writeFileSync(join(work, 'stages'), 'the code\n')
  const owed = stages(
    `work="${work}"
     for stage in unit 'screens light' 'screens dark' editor perf; do stage_green "$stage" || echo "$stage"; done`,
    { GATE_PART: 'screens' },
  )
  rmSync(work, { recursive: true })
  assert.deepEqual(owed.trim().split('\n'), ['screens light', 'screens dark', 'editor'])
})
