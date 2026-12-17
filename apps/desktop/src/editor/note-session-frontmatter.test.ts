import { describe, expect, it } from 'vitest'
import { frontmatterPatchToYaml } from './note-session-frontmatter'

describe('frontmatterPatchToYaml', () => {
  it('serializes a schema property field-by-field without dropping any', () => {
    // The block is spelled out key-by-key on purpose, which is exactly how a
    // newly added schema field goes missing: the typed relation target was
    // silently dropped here once, surviving the dialog but never the save.
    expect(
      frontmatterPatchToYaml({
        tagSchema: [
          { name: 'Company', key: 'company', type: 'relation', target: 'company' },
          {
            name: 'Status',
            key: 'status',
            type: 'select',
            options: ['to-read'],
            default: 'to-read',
          },
          {
            name: 'People',
            key: 'people',
            type: 'reverse',
            reverse: { tag: 'person', property: 'company' },
          },
          {
            name: 'With VAT',
            key: 'with-vat',
            type: 'formula',
            formula: { expression: 'prop("price") * 1.22' },
          },
        ],
      }),
    ).toEqual({
      kore: 'tag',
      lore: undefined,
      properties: [
        { name: 'Company', key: 'company', type: 'relation', target: 'company' },
        { name: 'Status', key: 'status', type: 'select', options: ['to-read'], default: 'to-read' },
        {
          name: 'People',
          key: 'people',
          type: 'reverse',
          reverse: { tag: 'person', property: 'company' },
        },
        {
          name: 'With VAT',
          key: 'with-vat',
          type: 'formula',
          formula: { expression: 'prop("price") * 1.22' },
        },
      ],
    })
  })

  it('keeps per-option colors on a schema save', () => {
    // Native and the Obsidian format store option colors beside the options;
    // a Tauri save that dropped them wiped every color the user picked.
    const yaml = frontmatterPatchToYaml({
      tagSchema: [
        {
          name: 'Status',
          key: 'status',
          type: 'select',
          options: ['Active', 'Done'],
          colors: { Active: 'green', Done: 'gray' },
        },
      ],
    })
    expect(yaml['properties']).toEqual([
      {
        name: 'Status',
        key: 'status',
        type: 'select',
        options: ['Active', 'Done'],
        colors: { Active: 'green', Done: 'gray' },
      },
    ])
  })
})
