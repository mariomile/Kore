/**
 * A folder or a note as an `AGENTS.md` or an agent writes it (`./Brain/`), by
 * its path in the vault (`Brain`); null when it is not in the vault, so that
 * neither can ever point Kore outside.
 */
export function pathInVault(written: string): string | null {
  const path = written.trim().replaceAll(/^(?:\.\/)+|\/+$/g, '')
  if (path === '' || path.startsWith('/') || path.includes('\\')) {
    return null
  }
  const isPlain = path
    .split('/')
    .every((segment) => segment !== '' && segment !== '.' && segment !== '..')
  return isPlain ? path : null
}

/** A note by its path in the vault, `.md` or not as it is written; null when that names none in there. */
export function noteInVault(written: string): string | null {
  const path = pathInVault(written)?.replace(/(?:\.md)?$/, '.md') ?? null
  return path === null || /(?:^|\/)\.*md$/.test(path) ? null : path
}
