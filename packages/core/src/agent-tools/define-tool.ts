import { z } from 'zod'
import { TaskToolError } from '../tasks/task-vault'

/**
 * How a tool that agents call over MCP is defined: its arguments once, as a
 * zod object, from which come both the JSON Schema agents see and the reading
 * of what they send. An argument the tool does not take is refused by name: a
 * misspelled `dry_run` that went unsaid would write for real.
 */

/** The arguments of a tool, as JSON Schema. */
export interface ToolInputSchema {
  readonly type: 'object'
  readonly properties: Readonly<Record<string, unknown>>
  readonly required?: readonly string[]
}

/** A tool for a host to serve: `Host` is what it reads and writes, `Caller` who calls it. */
export interface AgentTool<Host, Caller> {
  readonly name: string
  readonly description: string
  readonly inputSchema: ToolInputSchema
  readonly writes: boolean
  /** Refuses arguments that {@link run} would, before anything runs. */
  readonly check: (args: unknown) => void
  /** Runs with the arguments as they came in. */
  readonly run: (host: Host, args: unknown, caller: Caller) => Promise<unknown>
}

/** What {@link defineTool} takes. */
export interface ToolDefinition<Host, Caller, Shape extends z.ZodRawShape> {
  readonly name: string
  readonly description: string
  /** The arguments by name. */
  readonly input: Shape
  readonly writes: boolean
  readonly run: (host: Host, args: ToolArguments<Shape>, caller: Caller) => Promise<unknown>
}

/** The arguments of a tool once they are read. */
export type ToolArguments<Shape extends z.ZodRawShape> = z.output<
  z.ZodObject<Shape, z.core.$strict>
>

/**
 * `input` as the JSON Schema agents see. They pay for every character of it in
 * every session, so it leaves out what a refusal tells as well: patterns,
 * formats, that nothing is empty or zero, and that an object takes no other key.
 */
export function inputSchemaOf(input: z.ZodObject): ToolInputSchema {
  const { properties = {}, required } = z.toJSONSchema(input, {
    io: 'input',
    override: ({ jsonSchema }) => {
      delete jsonSchema.pattern
      delete jsonSchema.format
      delete jsonSchema.propertyNames
      if (jsonSchema.additionalProperties !== true) {
        delete jsonSchema.additionalProperties
      }
      for (const least of ['minLength', 'minItems', 'minimum'] as const) {
        if (jsonSchema[least] === 1) {
          delete jsonSchema[least]
        }
      }
      if (jsonSchema.maximum === Number.MAX_SAFE_INTEGER) {
        delete jsonSchema.maximum
      }
    },
  })
  return { type: 'object', properties, ...(required === undefined ? {} : { required }) }
}

/** `args` of `tool` read by `input`; refused with every problem there is, each under its name. */
export function readArguments<Input extends z.ZodType>(
  tool: string,
  input: Input,
  args: unknown,
): z.output<Input> {
  const { success, data, error } = input.safeParse(args, {
    error: (issue) => (issue.input === undefined ? 'is required' : undefined),
  })
  if (success) {
    return data
  }
  const problems = error.issues.flatMap((issue) =>
    issue.code === 'unrecognized_keys' && issue.path.length === 0
      ? issue.keys.map((key) => `\`${key}\` is not an argument of ${tool}`)
      : [`\`${issue.path.join('.') || 'arguments'}\`: ${issue.message}`],
  )
  throw new TaskToolError(problems.join('; '))
}

/** A tool out of its definition; see {@link AgentTool}. */
export function defineTool<Host, Caller, Shape extends z.ZodRawShape>(
  tool: ToolDefinition<Host, Caller, Shape>,
): AgentTool<Host, Caller> {
  const { name, description, writes } = tool
  const input = z.strictObject(tool.input)
  return {
    name,
    description,
    inputSchema: inputSchemaOf(input),
    writes,
    check: (args) => {
      readArguments(name, input, args)
    },
    run: async (host, args, caller) =>
      await tool.run(host, readArguments(name, input, args), caller),
  }
}
