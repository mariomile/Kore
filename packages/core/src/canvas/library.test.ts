import { describe, expect, it } from 'vitest'
import { parseCanvasFile } from './canvas-file'
import { canvasFolder, canvasThumbnail, isArchivedPath, newCanvasPath } from './library'

describe('isArchivedPath', () => {
  it('finds an archive folder at any depth, in any case', () => {
    expect(isArchivedPath('System/archive/Vault Map.canvas')).toBe(true)
    expect(isArchivedPath('Archived/Old.canvas')).toBe(true)
    expect(isArchivedPath('Active/Projects/Captoo.canvas')).toBe(false)
  })

  it('reads folders only, not the file name', () => {
    expect(isArchivedPath('archive.canvas')).toBe(false)
    expect(isArchivedPath('Projects/Archive plan.canvas')).toBe(false)
  })
})

describe('newCanvasPath', () => {
  it('names the file after the canvas, in its folder', () => {
    expect(newCanvasPath('Active/Projects', ' Roadmap ', [])).toBe('Active/Projects/Roadmap.canvas')
    expect(newCanvasPath('', 'Roadmap.canvas', [])).toBe('Roadmap.canvas')
  })

  it('numbers past a canvas already there, ignoring case', () => {
    const existing = ['Ideas/roadmap.canvas', 'Ideas/Roadmap 2.canvas']
    expect(newCanvasPath('Ideas', 'Roadmap', existing)).toBe('Ideas/Roadmap 3.canvas')
  })

  it('refuses a name a file cannot carry', () => {
    expect(() => newCanvasPath('', 'a/b', [])).toThrow(/canvas/i)
    expect(() => newCanvasPath('', '  ', [])).toThrow()
  })
})

describe('canvasFolder', () => {
  it('is the folder, or the root', () => {
    expect(canvasFolder('A/B/c.canvas')).toBe('A/B')
    expect(canvasFolder('c.canvas')).toBe('')
  })
})

describe('canvasThumbnail', () => {
  const canvas = parseCanvasFile(
    JSON.stringify({
      nodes: [
        {
          id: 't',
          type: 'text',
          x: 0,
          y: 0,
          width: 200,
          height: 100,
          text: '## **Problem**\nbody',
        },
        { id: 'g', type: 'group', x: -20, y: -20, width: 600, height: 300, label: 'Lean' },
        { id: 'f', type: 'file', x: 300, y: 0, width: 200, height: 100, file: 'Notes/Kore.md' },
        {
          id: 'l',
          type: 'link',
          x: 0,
          y: 150,
          width: 200,
          height: 60,
          url: 'https://www.figma.com/x',
        },
      ],
      edges: [{ id: 'e', fromNode: 't', toNode: 'f' }],
    }),
  )

  it('lays groups under cards and labels each by what it shows', () => {
    const thumbnail = canvasThumbnail(canvas)!
    expect(thumbnail.nodes.map((node) => [node.id, node.label])).toEqual([
      ['g', 'Lean'],
      ['t', 'Problem'],
      ['f', 'Kore'],
      ['l', 'figma.com'],
    ])
    expect(thumbnail.edges).toHaveLength(1)
  })

  it('frames the board with a margin', () => {
    const { viewBox } = canvasThumbnail(canvas)!
    expect(viewBox.x).toBeLessThan(-20)
    expect(viewBox.width).toBeGreaterThan(600)
  })

  it('is null for an empty board', () => {
    expect(canvasThumbnail({ nodes: [], edges: [] })).toBeNull()
  })
})
