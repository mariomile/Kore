# Testing

JS tests run on [Vitest](https://vitest.dev). Anything that needs a DOM uses
[Vitest browser mode](https://vitest.dev/guide/browser/) with the Playwright
provider, so it runs in a real browser. Rust tests are plain `cargo test`
(see `AGENTS.md`).

## Test projects

The root `vitest.config.ts` collects every app and package into one Vitest
workspace. Two packages split themselves into a browser project and a node
project:

- **`apps/desktop/vitest.browser.config.ts` (`browser`)**:
  `src/**/*.test.tsx`, executed in a real browser. Chromium by
  default; WebKit on demand (see below). Test files run sequentially
  (`fileParallelism: false`) because real keyboard focus is a per-page global.
- **`apps/desktop/vitest.node.config.ts` (`node`)**:
  `src/**/*.test.ts` plus `scripts/**/*.test.mjs`, executed in a plain node
  environment.
- **`packages/core/vitest.browser.config.ts` (`core-browser`)**:
  `src/**/*.test.tsx`. Only `meta-scrape` lives here: `parsePageMeta` uses
  the host's `DOMParser`, and in production that host is always a browser
  (the Tauri webview, or the extension), never node.
- **`packages/core/vitest.node.config.ts` (`core-node`)**: `src/**/*.test.ts`,
  the rest of the package, in a plain node environment.

`packages/db`, `packages/utils` and `apps/extension` are pure node and have
no config of their own.

The routing rule is the file extension, with no exception list: `.test.ts`
means "pure logic, node environment", `.test.tsx` means "needs a DOM, real
browser". A logic test that drives the DOM (through `renderHook` or document
event listeners) is named `.test.tsx` for that reason alone. There is no
jsdom anywhere.

## Browsers

Chromium is the default. WebKit matters because the production desktop app
renders in a Tauri `WKWebView`, which is WebKit; CI runs both on every PR.
Firefox is intentionally not part of the matrix.

```bash
# one-time: download the browsers
pnpm --filter @kore/desktop test:install

# run the browser project on Chromium
pnpm exec vitest run --project browser

# same, on WebKit
KORE_TEST_BROWSER=webkit pnpm exec vitest run --project browser

# watch a headed browser window while debugging
DEBUG=1 pnpm exec vitest --project browser path/to/test
```

## Console output fails tests

`vitest-fail-on-console` turns any `console.warn` / `console.error` during a
test into a failure, in every desktop project. The only exceptions are the
two reasoned regexes in `apps/desktop/src/test-utils/allowed-console.ts`.
The rules:

- PRs may only shrink the allowlist; a new entry needs a stated reason.
- An intentionally exercised error path asserts on the log:
  `vi.spyOn(console, 'error').mockImplementation(() => {})`, then
  `expect(spy).toHaveBeenCalledWith(...)`.
- A log caused by an incomplete IPC fake is a fake bug: answer the command
  with a response its schema accepts rather than tolerating the error.
- Use `act` from `@/test-utils/act`, never React's directly, and await it:
  React's own `act` outside `vitest-browser-react` warns that the
  environment is not configured for it.

## Browser test conventions

- Assert DOM state through locators with auto-retry:
  `await expect.element(page.getByTestId('x')).toBeVisible()`. No
  `document.querySelector`, no `vi.waitFor` around DOM reads (`vi.waitFor`
  stays for spy assertions and geometry reads).
- `page.locate('<css>')` (registered by `src/test-utils/locator.ts`) is the
  escape hatch for CSS selectors; prefer semantic locators (`getByRole`,
  `getByText`) or `data-testid`. Third-party intrinsic classes
  (`.ProseMirror`) are fine to locate.
- Counting matches needs `expectLocatorToHaveCount` from
  `src/test-utils/expect.ts` (`expect.element` silently picks the first
  match).
- Mount React components with `render` from `vitest-browser-react`; drive
  input with `userEvent` from `vitest/browser` (real key events, no
  `setup()`).
- The app stylesheet (`src/styles/index.css`, Tailwind included) is loaded in
  every browser test via `src/test-utils/setup-browser.ts`, so layout is
  real.
- Platform-specific skips need a stated engine difference, not a convenience
  skip.

## MCP answer eval

`apps/cli/tests/eval.rs` asks a fixture vault (`apps/cli/tests/eval/vault/`)
twenty questions over a real `kore mcp` session and scores each reply on
recall (the notes that answer it are named) and tokens (what the reply costs
an agent). It runs with `cargo test --workspace` and fails when recall drops
below `apps/cli/tests/eval/budget.json`, when the replies cost more tokens
than its ceiling, or when the memory kit's run log or transit leaks into a
reply. Like the performance budgets, the token ceiling only goes down: lower
it when a change makes answers leaner. To score a real vault with its own
questions (nothing is written):

```bash
KORE_EVAL_VAULT=~/Vaults/marioverse.ai KORE_EVAL_QUESTIONS=questions.json \
  cargo test -p kore-cli --test eval -- --ignored --nocapture
```
