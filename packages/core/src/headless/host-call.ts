import { z } from 'zod'
import { appErrorSchema } from '../errors'

/** Runs one native command: its JSON arguments in, its JSON reply out. */
export type HostCall = (command: string, args: string) => string

/** One command's outcome; the error is an `AppError`, so call sites branch on its `kind`. */
const replySchema = z.union([z.object({ ok: z.unknown() }), z.object({ error: appErrorSchema })])

/** Run a command of the `kore` CLI and return what it answers, or throw its `AppError`. */
export function callHost(call: HostCall, command: string, args: unknown): unknown {
  const reply = replySchema.parse(JSON.parse(call(command, JSON.stringify(args))))
  if ('error' in reply) {
    throw reply.error
  }
  return reply.ok
}
