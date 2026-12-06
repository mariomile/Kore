/**
 * Admission to native hybrid search. Each hybrid query embeds its text, and
 * the native embedding queue rejects work once it is full, so typing must not
 * fire one request per keystroke. A query first holds for
 * {@link HYBRID_ADMISSION_DELAY_MS} of quiet, then waits for the admitted
 * request ahead of it; one superseded on the way (its `signal` aborted) is
 * dropped before it reaches the queue. Admitted work always runs to the end.
 */

/** Quiet time a query must hold before it is admitted to native hybrid search. */
export const HYBRID_ADMISSION_DELAY_MS = 180

let active: Promise<unknown> | null = null

export async function admitHybrid<T>(signal: AbortSignal, run: () => Promise<T>): Promise<T> {
  await new Promise((resolve) => setTimeout(resolve, HYBRID_ADMISSION_DELAY_MS))
  signal.throwIfAborted()
  while (active !== null) {
    await active.catch(() => {})
    signal.throwIfAborted()
  }
  const request = run()
  active = request
  try {
    return await request
  } finally {
    active = null
  }
}
