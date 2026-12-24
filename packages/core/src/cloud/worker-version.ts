/**
 * The Kore Cloud Worker version this build of Kore ships (Plan 34). The
 * Worker reports it on `/info`; the app compares the two to know when the
 * Worker in the user's Cloudflare account is older than the one it carries.
 * Bump with any Worker API change. Dependency-free: the Worker imports it.
 *
 * Bump the major when the Worker needs a binding, migration, compatibility
 * date or cron that provision.ts did not write before: Native Mac installs
 * published Workers of its own major only, so a new major waits for a Native
 * build that writes the same (KoreCloudSetup.swift).
 */
export const WORKER_VERSION = '0.17.6'

/** True when version `a` (`x.y.z`) is older than `b`. Unparseable counts as older. */
export function isOlderVersion(a: string, b: string): boolean {
  const parse = (version: string) => version.split('.').map((part) => Number.parseInt(part, 10))
  const left = parse(a)
  const right = parse(b)
  for (let index = 0; index < Math.max(left.length, right.length); index += 1) {
    const x = left[index] ?? 0
    const y = right[index] ?? 0
    if (Number.isNaN(x)) {
      return true
    }
    if (x !== y) {
      return x < y
    }
  }
  return false
}
