import type { TagProperty } from '@kore/core/tags/tag-type'
import { expectedValue, fieldArity, optionsOf } from '@kore/core/tags/field-values'
import {
  requiredTarget,
  type TypeDefinition,
  type TypeDefinitions,
  typeNamed,
  typeOfOldTag,
} from '@kore/core/tags/type-contract'
import { hex } from './hex'
import { digest } from './secrets'
import { ToolError } from './tool-error'

/** The vault's types as the tools name and describe them to an agent. */

/** The type called `name`; refused, with the names there are, when the vault has none. */
export function requireType(types: TypeDefinitions, name: string): TypeDefinition {
  const type = typeNamed(types, name)
  if (type !== undefined) {
    return type
  }
  const meant = typeOfOldTag(types, name)
  throw new ToolError(
    `This vault has no type "${name}". Nothing was written, and no type is ever made up.`,
    'UNKNOWN_TYPE',
    {
      types: [...types.values()].map((known) => known.name),
      ...(meant === undefined ? {} : { suggestion: meant.name }),
    },
  )
}

/** Changes whenever what a note of the type may hold does. */
async function schemaRevision({ type }: TypeDefinition): Promise<string> {
  const { properties, extends: parents, folder, template } = type
  const schema = JSON.stringify([properties, parents, folder, template])
  return hex(await digest(schema)).slice(0, 12)
}

/** A type in brief, as `list_types` lists it. */
export interface TypeSummary {
  readonly name: string
  readonly path: string
  readonly description?: string
  readonly aliases?: readonly string[]
  readonly schema_revision: string
}

export async function typeSummary(definition: TypeDefinition): Promise<TypeSummary> {
  const { name, path, description, aliases } = definition
  return {
    name,
    path,
    ...(description === null ? {} : { description }),
    ...(aliases.length === 0 ? {} : { aliases }),
    schema_revision: await schemaRevision(definition),
  }
}

/** One field, as an agent fills it. */
export interface FieldSchema {
  readonly key: string
  /** Its name in the app, when it is not the key. */
  readonly label?: string
  readonly type: TagProperty['type']
  readonly takes: string
  readonly options?: readonly string[]
  readonly default?: string | number | boolean
  /** The type of note its links must lead to. */
  readonly target?: string
}

/** Everything an agent needs to write a note of a type. */
export interface TypeSchema extends TypeSummary {
  readonly builds_on?: readonly string[]
  readonly folder?: string
  readonly template?: string
  readonly fields: readonly FieldSchema[]
}

function fieldSchema(types: TypeDefinitions, property: TagProperty): FieldSchema {
  const { key, name, type, default: start } = property
  const options = optionsOf(property)
  const target = requiredTarget(types, property)
  const many = fieldArity(property) === 'many' ? 'a list of `options`' : 'one of `options`'
  return {
    key,
    ...(name === key ? {} : { label: name }),
    type,
    takes: options.length === 0 ? expectedValue(property) : many,
    ...(options.length === 0 ? {} : { options }),
    ...(start === undefined ? {} : { default: start }),
    ...(target === null ? {} : { target }),
  }
}

export async function typeSchema(
  types: TypeDefinitions,
  definition: TypeDefinition,
): Promise<TypeSchema> {
  const { properties, folder, template, extends: parents = [] } = definition.type
  return {
    ...(await typeSummary(definition)),
    ...(parents.length === 0 ? {} : { builds_on: parents }),
    ...(folder === undefined ? {} : { folder }),
    ...(template === undefined ? {} : { template }),
    fields: properties.map((property) => fieldSchema(types, property)),
  }
}

/** Refuse a note written for another revision of `definition` than the vault has now. */
export async function requireSchema(
  types: TypeDefinitions,
  definition: TypeDefinition,
  expected: string,
): Promise<void> {
  if (expected !== (await schemaRevision(definition))) {
    throw new ToolError(
      'The type changed since you read its schema. Nothing was written: check the values against `schema` and call again with its schema_revision.',
      'SCHEMA_CHANGED',
      { schema: await typeSchema(types, definition) },
    )
  }
}
