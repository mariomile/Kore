// The parts of the iPhone's release gate that run in the cloud
// (apps/ios-native/scripts/gate-stages.sh and cloud-gate.sh).
import assert from 'node:assert/strict'
import { execFile, execFileSync } from 'node:child_process'
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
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

/** What cloud-gate.sh takes as passed on a commit whose jobs are `jobs`, one run each list. */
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
    const { stdout } = await run(join(repo, 'app/scripts/cloud-gate.sh'), {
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
    [job('plan'), job('gate (units)'), job('gate (light)', 'failure'), job('gate (dark)', null)],
    [job('gate (dark)'), job('iphone (full, light)'), job('gate (speed)')],
  ])
  assert.deepEqual(found.toSorted(), ['dark', 'units'])
})

test('takes nothing when the code here is not the commit that passed', async () => {
  const green = [[job('gate (units)')]]
  assert.deepEqual(await passed(green, { changed: true }), [])
  assert.deepEqual(await passed(green, { otherCommit: true }), [])
})

test('the cloud has a job for every part but speed, and no part names a stage no gate runs', () => {
  const parts = /part: \[(units[^\]]*)\]/.exec(readFileSync(WORKFLOW, 'utf8'))[1].split(', ')
  assert.deepEqual(parts, ['units', 'light', 'dark'])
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
    `work="${work}"; mine="$(part_stages light)"
     for stage in unit 'screens light' 'screens dark' editor perf; do stage_green "$stage" || echo "$stage"; done`,
    { GATE_PART: 'light' },
  )
  rmSync(work, { recursive: true })
  assert.deepEqual(owed.trim().split('\n'), ['screens light', 'editor'])
})
