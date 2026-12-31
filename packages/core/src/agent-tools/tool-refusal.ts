/** Why a tool did not do what an agent asked: for the agent to read, not a crash. */
export class ToolRefusal extends Error {
  constructor(
    message: string,
    /** `notFound` when nothing answers the name given. */
    readonly kind: 'refused' | 'notFound' = 'refused',
  ) {
    super(message)
  }
}
