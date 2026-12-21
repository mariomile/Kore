// Decides which CI jobs a run needs (the `detect changes` job in ci.yml), so a
// pull request waits only for the checks its files can break.
//
//   node scripts/ci-plan.mjs <event> [changed files on stdin]
//
// Prints `app=` and `rust=` lines for $GITHUB_OUTPUT. For a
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
      'skills/',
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

const event = process.argv[2]
const files = event === 'pull_request' ? readFileSync(0, 'utf8').split('\n').filter(Boolean) : null

const app = files ? files.some((file) => !DOCS.test(file)) : true
const rust = files ? files.some((file) => RUST.test(file)) : true

console.log(`app=${app}`)
console.log(`rust=${rust}`)
