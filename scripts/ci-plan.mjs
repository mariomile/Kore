// Decides which CI jobs a run needs (the `detect changes` job in ci.yml), so a
// pull request waits only for the checks its files can break.
//
//   node scripts/ci-plan.mjs <event> [changed files on stdin]
//
// Prints `app=`, `rust=` and `tests=` lines for $GITHUB_OUTPUT. For a
// pull_request the changed files come on stdin; any other event (push to
// master, workflow_dispatch) runs everything.

import { readFileSync } from 'node:fs'

// Docs only: lint still runs (it checks names and formatting in Markdown too),
// tests and the perf gate do not.
const DOCS = /^(?:docs\/|\.pr-shots\/|[^/]+\.md$)/

// Rust, plus every file a Rust build or test reads across the language
// boundary (include_str! and the parity fixtures). Add a path here when a crate
// starts reading a file outside its folder, or its tests stop running on PRs.
const RUST = new RegExp(
  '^(?:' +
    [
      String.raw`Cargo\.(?:toml|lock)`,
      'rust-toolchain',
      'crates/',
      'plugins/',
      'apps/(?:cli|native-host|desktop/src-tauri)/',
      String.raw`apps/desktop/scripts/build-sidecar\.mjs`,
      'fixtures/',
      'design-system/tokens/',
      String.raw`packages/core/src/tags/tag-type\.ts`,
      'packages/core/src/actions/capture-envelope',
      String.raw`\.github/workflows/ci\.yml`,
      String.raw`scripts/ci-plan\.mjs`,
    ].join('|') +
    ')',
)

function shards(count, config) {
  return Array.from({ length: count }, (_, i) => ({
    ...config,
    name: `${config.name} ${i + 1}/${count}`,
    shard: `${i + 1}/${count}`,
  }))
}

// Chromium is the full run: every project, including the ones that never read
// KORE_TEST_BROWSER. WebKit covers the engine the production Tauri webview
// uses, so it runs only the two browser projects, on Linux (same engine, no
// macOS runner queue). Pushes to master also run it on macOS as a safety net
// for platform-only differences.
const BROWSER_PROJECTS = '--project browser --project core-browser'

function testMatrix(event) {
  return [
    ...shards(3, { name: 'chromium', os: 'ubuntu-latest', browser: 'chromium', projects: '' }),
    ...shards(4, {
      name: 'webkit',
      os: 'ubuntu-latest',
      browser: 'webkit',
      projects: BROWSER_PROJECTS,
    }),
    ...(event === 'pull_request'
      ? []
      : shards(3, {
          name: 'webkit macOS',
          os: 'macos-latest',
          browser: 'webkit',
          projects: BROWSER_PROJECTS,
        })),
  ]
}

const event = process.argv[2]
const files = event === 'pull_request' ? readFileSync(0, 'utf8').split('\n').filter(Boolean) : null

const app = files ? files.some((file) => !DOCS.test(file)) : true
const rust = files ? files.some((file) => RUST.test(file)) : true

console.log(`app=${app}`)
console.log(`rust=${rust}`)
console.log(`tests=${JSON.stringify(testMatrix(event))}`)
