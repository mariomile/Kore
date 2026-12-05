#!/usr/bin/env node
// Kore's own icons for the native prototype: the same Solar `-linear` glyphs
// (and the hand-drawn customs) the Tauri app draws, read from its generated
// components and written as template SVGs into an asset catalog. Run from
// anywhere: `node apps/ios-native/scripts/generate-icons.mjs`.
//
// A vector asset scales its stroke with its size, while the iPhone app holds
// one drawn weight of about 1.5 pt at every size (`--icon-stroke`,
// apps/desktop/src/styles/index.css). So each glyph is written three times
// with the grid stroke that lands near 1.5 pt where it is drawn: `Name-s`
// (2.0, 14 to 19 pt), `Name` (1.5, 20 to 30 pt), `Name-l` (1.0, empty
// states at 36 to 48 pt). `KoreIcon` and `UIImage.kore` pick one.

import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const icons = join(here, '../../desktop/src/components/icons')
const out = join(here, '../KoreNative/Resources/Icons.xcassets')

/** The glyphs the native app uses. Add a name here, then re-run. */
const USED = [
  'CheckCircle', 'ChevronDown', 'ChevronRight', 'Circle', 'Close', 'Copy',
  'ExternalLink', 'Folder', 'Hash', 'Link', 'List', 'Checklist', 'MoreHorizontal',
  'Note', 'NoteEdit', 'NotePlus', 'Notes', 'Pin', 'PinOff', 'Search', 'SearchOff',
  'Share', 'WikiLink', 'Bold', 'Heading', 'Settings', 'SortVertical', 'LayoutGrid', 'Chat', 'Plus',
  'ArrowUp', 'Microphone', 'Sparkles', 'History', 'Stop', 'PanelLeft', 'Paperclip', 'Image', 'Calendar',
  'Trash', 'Pencil', 'FolderMove', 'Inbox', 'Flag', 'Archive', 'ChevronLeft', 'Lock', 'Bot', 'Cloud', 'Check',
  'Undo', 'FolderOpen', 'CalendarDays', 'Sliders', 'Globe', 'ArrowLeft', 'Info', 'Star', 'Home', 'Sun',
  'Refresh', 'CloudOff', 'Locate', 'AlertTriangle', 'Book', 'FolderPlus', 'Camera', 'User', 'Plug',
]

/**
 * Glyphs the native editor needs that the Tauri app has no component for
 * (its toolbar has no bold or heading button). Solar `-linear` bodies,
 * copied from @iconify-json/solar 1.2.9 without the shared stroke.
 */
const EXTRAS = {
  // Solar `text-bold-linear`.
  Bold: '<path d="M5 4.6087C5 3.16795 6.16795 2 7.6087 2H12C14.7614 2 17 4.23858 17 7C17 9.76142 14.7614 12 12 12H5V4.6087Z"/><path d="M5 12H14C16.7614 12 19 14.2386 19 17C19 19.7614 16.7614 22 14 22H7.05882C5.92177 22 5 21.0782 5 19.9412V12Z"/>',
  // Solar `camera-linear`: the chat's + sheet (Kore's desktop set has none).
  Camera: '<circle cx="12" cy="13" r="3"/><path d="M9.778 21h4.444c3.121 0 4.682 0 5.803-.735a4.4 4.4 0 0 0 1.226-1.204c.749-1.1.749-2.633.749-5.697s0-4.597-.749-5.697a4.4 4.4 0 0 0-1.226-1.204c-.72-.473-1.622-.642-3.003-.702c-.659 0-1.226-.49-1.355-1.125A2.064 2.064 0 0 0 13.634 3h-3.268c-.988 0-1.839.685-2.033 1.636c-.129.635-.696 1.125-1.355 1.125c-1.38.06-2.282.23-3.003.702A4.4 4.4 0 0 0 2.75 7.667C2 8.767 2 10.299 2 13.364s0 4.596.749 5.697c.324.476.74.885 1.226 1.204C5.096 21 6.657 21 9.778 21Z"/><path stroke-linecap="round" d="M19 10h-1"/>',
  // Solar `text-format-linear`.
  Heading: '<g stroke-linecap="round" stroke-linejoin="round"><path d="M12 3H8C6.11438 3 5.17157 3 4.58579 3.58579C4 4.17157 4 5.11438 4 7V7.95M12 3H16C17.8856 3 18.8284 3 19.4142 3.58579C20 4.17157 20 5.11438 20 7V7.95M12 3V21"/><path d="M7 21H17"/></g>',
}

/** `createIcon('Name', <JSX>)` bodies from a component file, as SVG markup. */
function bodies(file) {
  const source = readFileSync(join(icons, file), 'utf8')
  const found = {}
  const pattern = /createIcon\(\s*'(\w+)',\s*([\s\S]*?)\s*,?\s*\)\n/g
  for (const [, name, jsx] of source.matchAll(pattern)) {
    // A body with a JS expression (a computed transform) has no static SVG.
    if (jsx.includes('{')) continue
    found[name] = jsx
      .replace(/^<>|<\/>$/g, '')
      .replace(/\s+([a-z]+[A-Z][\w]*)=/g, (_, attr) => ` ${attr.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)}=`)
      .replace(/currentColor/g, '#000')
      .replace(/\s*\n\s*/g, ' ')
      .replace(/>\s+</g, '><')
      .trim()
  }
  return found
}

const all = { ...bodies('solar-icons.gen.tsx'), ...bodies('custom-icons.tsx'), ...EXTRAS }
const missing = USED.filter((name) => !all[name])
if (missing.length) throw new Error(`No static body for: ${missing.join(', ')}`)

rmSync(out, { recursive: true, force: true })
mkdirSync(out, { recursive: true })
writeFileSync(join(out, 'Contents.json'), JSON.stringify({ info: { author: 'xcode', version: 1 } }, null, 2) + '\n')

for (const name of USED) {
  for (const [suffix, stroke] of [['-s', 2], ['', 1.5], ['-l', 1]]) {
    const set = join(out, `${name}${suffix}.imageset`)
    mkdirSync(set)
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="${stroke}">${all[name]}</svg>\n`
    writeFileSync(join(set, `${name}${suffix}.svg`), svg)
    writeFileSync(join(set, 'Contents.json'), JSON.stringify({
      images: [{ filename: `${name}${suffix}.svg`, idiom: 'universal' }],
      info: { author: 'xcode', version: 1 },
      properties: { 'preserves-vector-representation': true, 'template-rendering-intent': 'template' },
    }, null, 2) + '\n')
  }
}
console.log(`${USED.length} icons → ${out}`)
