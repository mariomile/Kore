/** Node stand-in for the `cloudflare:workers` module the OAuth provider imports. */
export class WorkerEntrypoint {}

/** Node stand-in for Durable Objects; tests exercise the routing, not the runtime. */
export class DurableObject<Env = unknown> {
  protected ctx: unknown
  protected env: Env
  constructor(ctx: unknown, env: Env) {
    this.ctx = ctx
    this.env = env
  }
}
