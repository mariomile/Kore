/**
 * Constants the Worker and its tests share. They live outside `worker.ts`
 * because workerd treats every named export of the main module as an
 * entrypoint and refuses to start on one that is not a handler.
 */

/** The Worker's own version, reported on `/info`; it lives in core so the app can compare. */
export { WORKER_VERSION } from '@kore/core/cloud/worker-version'

/**
 * Dynamic client registrations allowed per day. Registration is open (the
 * MCP spec requires it) and each one writes to KV, whose free tier allows
 * 1,000 writes a day: a cap far above a person's own agents keeps a stranger
 * with the URL from spending that budget and blocking sign-ins.
 */
export const MAX_REGISTRATIONS_PER_DAY = 25

/**
 * Consent pages opened per day. The page is public and each one writes to D1,
 * whose free tier allows 100,000 written rows a day, shared with the notes'
 * own sync: the cap keeps a stranger with the URL from spending it.
 */
export const MAX_CONSENT_PAGES_PER_DAY = 200

/**
 * How long an agent stays connected without using Kore: each use starts the
 * count again. The OAuth library's default is a fixed 30 days from the
 * approval, which signs out an agent that works every day.
 */
export const AGENT_IDLE_SECONDS = 90 * 24 * 60 * 60

/**
 * How long a client registration lasts. The library renews it only on a use
 * past its half-life, so it takes twice the idle time to never end first.
 */
export const REGISTRATION_SECONDS = 2 * AGENT_IDLE_SECONDS
