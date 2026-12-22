import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'

const SCRIPT = fileURLToPath(new URL('../../../scripts/check-public-content.mjs', import.meta.url))

/** Runs the check the way CI does; returns its exit code and the findings it annotates. */
function check(diff) {
  const run = spawnSync(process.execPath, [SCRIPT], { input: diff, encoding: 'utf8' })
  const findings = [...run.stderr.matchAll(/^::error::(.*)$/gm)].map((match) => match[1])
  return { status: run.status, findings }
}

// Joined here so the check does not flag this file.
const EMAIL = ['ada', 'gmail.com'].join('@')
const PHONE = ['+39', '333', '1234567'].join(' ')

function added(path, line) {
  const body =
    line === undefined
      ? 'Binary files /dev/null and b/x differ'
      : `+++ b/${path}\n@@ -0,0 +1 @@\n+${line}`
  return `diff --git a/${path} b/${path}\nnew file mode 100644\nindex 0000000..1a2b3c4\n${body}\n`
}

describe('check-public-content', () => {
  it('refuses captures outside the app assets and personal contact details', () => {
    expect(
      check(
        added('bench/a b/apps/desktop/src/note.png') +
          added('docs/a.md', `++ write to ${EMAIL}`) +
          added('docs/b.md', `call ${PHONE}`),
      ),
    ).toEqual({
      status: 1,
      findings: [
        "bench/a b/apps/desktop/src/note.png: a capture, document or archive outside the app's assets",
        'docs/a.md: a personal email',
        'docs/b.md: a phone number',
      ],
    })
  })

  it('refuses internal documents, and keeps public docs and bench scripts', () => {
    expect(
      check(
        added('docs/plans/36-next.md', 'a plan') +
          added('apps/ios-native/bench/spec/editor.md', 'a spec') +
          added('docs/privacy.md', 'public') +
          added('apps/ios-native/bench/make-bench-vault.py', 'pass'),
      ).findings,
    ).toEqual([
      'docs/plans/36-next.md: an internal document',
      'apps/ios-native/bench/spec/editor.md: an internal document',
    ])
  })

  it('lets app assets, PR shots, example addresses, deletions and existing pictures through', () => {
    expect(
      check(
        added('apps/desktop/src/assets/app-icon.png') +
          added('.pr-shots/12/mac-light.png') +
          added('docs/a.md', 'write to ada@example.com') +
          'diff --git a/bench/x.png b/bench/x.png\ndeleted file mode 100644\nindex 1a2b3c4..0000000\n' +
          'diff --git a/bench/y.png b/bench/y.png\nindex 1a2b3c4..5d6e7f8 100644\n',
      ),
    ).toEqual({ status: 0, findings: [] })
  })
})
