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
  'Slash',
  'Replace',
  'CalendarClock',
  'Layers',
  'AlarmClock',
  'IndentDecrease',
  'IndentIncrease',
  'ArrowDown',
  'CheckCircle',
  'ChevronDown',
  'ChevronUp',
  'Eye',
  'EyeClosed',
  'ChevronRight',
  'Circle',
  'Close',
  'Copy',
  'ExternalLink',
  'Folder',
  'Hash',
  'Link',
  'List',
  'Checklist',
  'MoreHorizontal',
  'Note',
  'NoteEdit',
  'NotePlus',
  'Notes',
  'Pin',
  'PinOff',
  'Search',
  'SearchOff',
  'Share',
  'WikiLink',
  'Bold',
  'Italic',
  'Strikethrough',
  'Highlight',
  'Heading',
  'Settings',
  'SortVertical',
  'LayoutGrid',
  'Chat',
  'Plus',
  'ArrowUp',
  'Microphone',
  'Sparkles',
  'Bolt',
  'History',
  'Stop',
  'PanelLeft',
  'Paperclip',
  'Image',
  'Calendar',
  'Trash',
  'Pencil',
  'FolderMove',
  'Inbox',
  'Flag',
  'Archive',
  'ChevronLeft',
  'Lock',
  'Bot',
  'Cloud',
  'Check',
  'Undo',
  'FolderOpen',
  'CalendarDays',
  'Sliders',
  'Globe',
  'ArrowLeft',
  'Info',
  'Star',
  'Home',
  'Sun',
  'Notebook',
  'Refresh',
  'CloudOff',
  'Locate',
  'Play',
  'Pause',
  'Volume',
  'VolumeOff',
  'AlertTriangle',
  'Book',
  'FolderPlus',
  'Camera',
  'User',
  'Plug',
  'Quote',
  'Code',
  'NumberedList',
  'HardDrive',
  'Monitor',
  'Phone',
  'GithubMark',
  'ICloudMark',
  'ArrowRight',
  'SunDim',
  'TableView',
  'BoardView',
  'TimelineView',
  'Graph',
  'SplitRight',
  'SplitDown',
  'SwapHorizontal',
  'Maximize',
  'PopOut',
]

/**
 * Glyphs the native editor needs that the Tauri app has no component for
 * (its toolbar has no bold or heading button). Solar `-linear` bodies,
 * copied from @iconify-json/solar 1.2.9 without the shared stroke.
 */
const EXTRAS = {
  // Solar `text-italic-linear`: the format bar.
  Italic:
    '<path stroke-linecap="round" stroke-linejoin="round" d="M3 22H9M9 22H15M9 22L15 2M9 2H15M15 2H21"/>',
  // Solar `text-cross-linear`: the format bar.
  Strikethrough:
    '<g stroke-linecap="round"><path stroke-linejoin="round" d="M12 3H8C6.11438 3 5.17157 3 4.58579 3.58579C4 4.17157 4 5.11438 4 7V7.95M12 3H16C17.8856 3 18.8284 3 19.4142 3.58579C20 4.17157 20 5.11438 20 7V7.95M12 3V9M12 21V15"/><path stroke-linejoin="round" d="M7 21H17"/><path d="M4 12H20"/></g>',
  // Solar `pen-2-linear`: the format bar.
  Highlight:
    '<g stroke-linecap="round"><path d="M4 22H20"/><path d="M13.8881 3.66293L14.6296 2.92142C15.8581 1.69286 17.85 1.69286 19.0786 2.92142C20.3071 4.14999 20.3071 6.14188 19.0786 7.37044L18.3371 8.11195M13.8881 3.66293C13.8881 3.66293 13.9807 5.23862 15.3711 6.62894C16.7614 8.01926 18.3371 8.11195 18.3371 8.11195M13.8881 3.66293L7.07106 10.4799C6.60933 10.9416 6.37846 11.1725 6.17992 11.4271C5.94571 11.7273 5.74491 12.0522 5.58107 12.396C5.44219 12.6874 5.33894 12.9972 5.13245 13.6167L4.25745 16.2417M4.25745 16.2417L4.04356 16.8833C3.94194 17.1882 4.02128 17.5243 4.2485 17.7515C4.47573 17.9787 4.81182 18.0581 5.11667 17.9564L5.75834 17.7426L8.38334 16.8675C9.00282 16.6611 9.31256 16.5578 9.60398 16.4189C9.94775 16.2551 10.2727 16.0543 10.5729 15.8201C10.8275 15.6215 11.0584 15.3907 11.5201 14.9289L18.3371 8.11195M5.75834 17.7426L4.25745 16.2417"/></g>',
  // Solar `text-bold-linear`.
  Bold: '<path d="M5 4.6087C5 3.16795 6.16795 2 7.6087 2H12C14.7614 2 17 4.23858 17 7C17 9.76142 14.7614 12 12 12H5V4.6087Z"/><path d="M5 12H14C16.7614 12 19 14.2386 19 17C19 19.7614 16.7614 22 14 22H7.05882C5.92177 22 5 21.0782 5 19.9412V12Z"/>',
  // Solar `camera-linear`: the chat's + sheet (Kore's desktop set has none).
  Camera:
    '<circle cx="12" cy="13" r="3"/><path d="M9.778 21h4.444c3.121 0 4.682 0 5.803-.735a4.4 4.4 0 0 0 1.226-1.204c.749-1.1.749-2.633.749-5.697s0-4.597-.749-5.697a4.4 4.4 0 0 0-1.226-1.204c-.72-.473-1.622-.642-3.003-.702c-.659 0-1.226-.49-1.355-1.125A2.064 2.064 0 0 0 13.634 3h-3.268c-.988 0-1.839.685-2.033 1.636c-.129.635-.696 1.125-1.355 1.125c-1.38.06-2.282.23-3.003.702A4.4 4.4 0 0 0 2.75 7.667C2 8.767 2 10.299 2 13.364s0 4.596.749 5.697c.324.476.74.885 1.226 1.204C5.096 21 6.657 21 9.778 21Z"/><path stroke-linecap="round" d="M19 10h-1"/>',
  // Solar `code-linear`: the editor's slash menu.
  Code: '<g stroke-linecap="round"><path d="M17 7.82959L18.6965 9.35641C20.239 10.7447 21.0103 11.4389 21.0103 12.3296C21.0103 13.2203 20.239 13.9145 18.6965 15.3028L17 16.8296"/><path d="M13.9868 5L12 12.4149L10.0132 19.8297"/><path d="M7.00005 7.82959L5.30358 9.35641C3.76102 10.7447 2.98975 11.4389 2.98975 12.3296C2.98975 13.2203 3.76102 13.9145 5.30358 15.3028L7.00005 16.8296"/></g>',
  // Solar `align-left-linear`: a bar and the quoted lines beside it (Solar has no quote glyph).
  Quote:
    '<path stroke-linecap="round" d="M3 2V22"/><path d="M7 7.5C7 6.56538 7 6.09808 7.20096 5.75C7.33261 5.52197 7.52197 5.33261 7.75 5.20096C8.09808 5 8.56538 5 9.5 5H18.5C19.4346 5 19.9019 5 20.25 5.20096C20.478 5.33261 20.6674 5.52197 20.799 5.75C21 6.09808 21 6.56538 21 7.5C21 8.43462 21 8.90192 20.799 9.25C20.6674 9.47803 20.478 9.66739 20.25 9.79904C19.9019 10 19.4346 10 18.5 10H9.5C8.56538 10 8.09808 10 7.75 9.79904C7.52197 9.66739 7.33261 9.47803 7.20096 9.25C7 8.90192 7 8.43462 7 7.5Z"/><path d="M7 16.5C7 15.5654 7 15.0981 7.20096 14.75C7.33261 14.522 7.52197 14.3326 7.75 14.201C8.09808 14 8.56538 14 9.5 14H15.5C16.4346 14 16.9019 14 17.25 14.201C17.478 14.3326 17.6674 14.522 17.799 14.75C18 15.0981 18 15.5654 18 16.5C18 17.4346 18 17.9019 17.799 18.25C17.6674 18.478 17.478 18.6674 17.25 18.799C16.9019 19 16.4346 19 15.5 19H9.5C8.56538 19 8.09808 19 7.75 18.799C7.52197 18.6674 7.33261 18.478 7.20096 18.25C7 17.9019 7 17.4346 7 16.5Z"/>',
  // Hand-drawn on Solar `list-linear`'s strokes: two rows numbered 1 and 2 (Solar has no numbered list).
  NumberedList:
    '<g stroke-linecap="round" stroke-linejoin="round"><path d="M4 5L5.5 4V9"/><path d="M4 15.2C4.2 14.5 4.8 14 5.6 14C6.4 14 7 14.6 7 15.3C7 16.6 4 17.4 4 20H7"/><path d="M11 6.5H20"/><path d="M11 17H20"/></g>',
  // Solar `pause-linear`: an audio file's player.
  Pause:
    '<path d="M2 6C2 4.11438 2 3.17157 2.58579 2.58579C3.17157 2 4.11438 2 6 2C7.88562 2 8.82843 2 9.41421 2.58579C10 3.17157 10 4.11438 10 6V18C10 19.8856 10 20.8284 9.41421 21.4142C8.82843 22 7.88562 22 6 22C4.11438 22 3.17157 22 2.58579 21.4142C2 20.8284 2 19.8856 2 18V6Z"/><path d="M14 6C14 4.11438 14 3.17157 14.5858 2.58579C15.1716 2 16.1144 2 18 2C19.8856 2 20.8284 2 21.4142 2.58579C22 3.17157 22 4.11438 22 6V18C22 19.8856 22 20.8284 21.4142 21.4142C20.8284 22 19.8856 22 18 22C16.1144 22 15.1716 22 14.5858 21.4142C14 20.8284 14 19.8856 14 18V6Z"/>',
  // Solar `volume-loud-linear`: an audio file's player.
  Volume:
    '<path d="M1.53479 10.9714C1.60847 9.76255 1.64531 9.15814 1.95854 8.57679C2.24473 8.04563 2.7923 7.53042 3.33988 7.27707C3.93921 6.99979 4.62617 6.99979 6.00008 6.99979C6.51215 6.99979 6.76819 6.99979 7.0162 6.95791C7.26138 6.9165 7.50046 6.84478 7.72795 6.74438C7.95806 6.64283 8.17181 6.50189 8.59932 6.22002L8.81825 6.07566C11.3612 4.39898 12.6327 3.56063 13.7001 3.92487C13.9047 3.9947 14.1028 4.09551 14.2797 4.21984C15.2024 4.86829 15.2725 6.37699 15.4127 9.3944C15.4646 10.5117 15.5 11.4679 15.5 11.9998C15.5 12.5317 15.4646 13.4879 15.4127 14.6052C15.2725 17.6226 15.2024 19.1313 14.2797 19.7797C14.1028 19.9041 13.9047 20.0049 13.7001 20.0747C12.6327 20.4389 11.3612 19.6006 8.81825 17.9239L8.59932 17.7796C8.17181 17.4977 7.95806 17.3567 7.72795 17.2552C7.50046 17.1548 7.26138 17.0831 7.0162 17.0417C6.76819 16.9998 6.51215 16.9998 6.00008 16.9998C4.62617 16.9998 3.93921 16.9998 3.33988 16.7225C2.7923 16.4692 2.24473 15.9539 1.95854 15.4228C1.64531 14.8414 1.60847 14.237 1.53479 13.0282C1.51299 12.6706 1.5 12.3222 1.5 11.9998C1.5 11.6774 1.51299 11.329 1.53479 10.9714Z"/><path stroke-linecap="round" d="M20 6C20 6 21.5 7.8 21.5 12C21.5 16.2 20 18 20 18"/><path stroke-linecap="round" d="M18 9C18 9 18.5 9.9 18.5 12C18.5 14.1 18 15 18 15"/>',
  // Solar `volume-cross-linear`: an audio file's player.
  VolumeOff:
    '<g stroke-linecap="round"><path d="M15.5 11.9998C15.5 12.5317 15.4646 13.4879 15.4127 14.6052C15.2725 17.6226 15.2024 19.1313 14.2797 19.7797C14.1028 19.9041 13.9047 20.0049 13.7001 20.0747C12.7327 20.4048 11.5975 19.747 9.5 18.3725M7.0162 17.0417C6.76819 16.9998 6.51215 16.9998 6.00008 16.9998C4.62617 16.9998 3.93921 16.9998 3.33988 16.7225C2.7923 16.4692 2.24473 15.9539 1.95854 15.4228C1.64531 14.8414 1.60847 14.237 1.53479 13.0282C1.51299 12.6706 1.5 12.3222 1.5 11.9998C1.5 11.6774 1.51299 11.329 1.53479 10.9714C1.60847 9.76255 1.64531 9.15814 1.95854 8.57679C2.24473 8.04563 2.7923 7.53042 3.33988 7.27707C3.93921 6.99979 4.62617 6.99979 6.00008 6.99979C6.51215 6.99979 6.76819 6.99979 7.0162 6.95791C7.26138 6.9165 7.50046 6.84478 7.72795 6.74438C7.95806 6.64283 8.17181 6.50189 8.59932 6.22002L8.81825 6.07566C11.3612 4.39898 12.6327 3.56063 13.7001 3.92487C13.9047 3.9947 14.1028 4.09551 14.2797 4.21984C15.115 4.80685 15.2516 6.09882 15.374 8.57679"/><path d="M20 18C20 18 21.5 16.2 21.5 12C21.5 9.56658 20.9965 7.93882 20.5729 7"/><path d="M18 15C18 15 18.5 14.1 18.5 12C18.5 11.1381 18.4158 10.4784 18.3165 10"/><path d="M22 2L2 22"/></g>',
  // Solar `text-format-linear`.
  Heading:
    '<g stroke-linecap="round" stroke-linejoin="round"><path d="M12 3H8C6.11438 3 5.17157 3 4.58579 3.58579C4 4.17157 4 5.11438 4 7V7.95M12 3H16C17.8856 3 18.8284 3 19.4142 3.58579C20 4.17157 20 5.11438 20 7V7.95M12 3V21"/><path d="M7 21H17"/></g>',
}

/** Brand marks filled rather than stroked (simple-icons 14.0.0, CC0): iCloud Drive's tile in Settings, Sync. */
const BRANDS = {
  ICloudMark:
    '<path fill="#000" stroke="none" d="M13.762 4.29a6.51 6.51 0 0 0-5.669 3.332 3.571 3.571 0 0 0-1.558-.36 3.571 3.571 0 0 0-3.516 3A4.918 4.918 0 0 0 0 14.796a4.918 4.918 0 0 0 4.92 4.914 4.93 4.93 0 0 0 .617-.045h14.42c2.305-.272 4.041-2.258 4.043-4.589v-.009a4.594 4.594 0 0 0-3.727-4.508 6.51 6.51 0 0 0-6.511-6.27z"/>',
}

/**
 * Logos a type can carry (`icon:x`, `icon:readwise`; `NoteType.logo` gives them
 * to the types of those names): filled, drawn to the size of the glyphs beside
 * them. X is `BrandX` at three quarters; the Readwise R is traced from its
 * app icon.
 */
const TYPE_LOGOS = {
  'Sym-x':
    '<path fill="#000" stroke="none" transform="translate(3 3) scale(.75)" d="M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z"/>',
  'Sym-readwise':
    '<path fill="#000" fill-rule="evenodd" stroke="none" d="M3.76 20.33C3.74 20.29 3.74 20.07 3.75 19.84L3.76 19.42L3.96 19.41C4.51 19.37 5.04 19.20 5.21 19.02C5.53 18.65 5.51 19.13 5.51 12.03L5.51 5.53L5.38 5.28C5.19 4.91 4.69 4.66 4.10 4.66C3.78 4.66 3.73 4.60 3.73 4.09L3.73 3.65L8.49 3.65C11.60 3.65 13.43 3.67 13.76 3.71C14.51 3.80 15.41 3.98 15.80 4.11C16.11 4.21 16.21 4.25 16.55 4.40C18.29 5.16 19.04 7.27 18.42 9.68C18.14 10.77 17.18 11.68 15.91 12.08C15.24 12.29 15.17 12.31 15.02 12.31C14.79 12.31 14.80 12.38 15.07 12.82C15.35 13.26 15.64 13.73 16.00 14.32C16.12 14.51 16.32 14.84 16.44 15.04C16.57 15.24 16.76 15.56 16.88 15.75C17.37 16.54 17.59 16.91 17.77 17.19C17.88 17.35 17.96 17.49 17.96 17.51C17.96 17.58 18.67 18.59 18.83 18.75C19.17 19.09 19.81 19.39 20.19 19.39C20.32 19.39 20.32 19.41 20.32 19.90L20.32 20.41L17.83 20.41L15.34 20.41L13.63 17.56C12.69 15.99 11.91 14.68 11.89 14.65C11.88 14.61 11.80 14.48 11.71 14.35C11.62 14.22 11.55 14.10 11.55 14.08C11.55 14.06 11.47 13.93 11.38 13.80C11.29 13.66 11.21 13.54 11.21 13.52C11.21 13.50 11.17 13.41 11.11 13.33C11.05 13.25 10.94 13.07 10.86 12.93L10.72 12.67L10.12 12.66L9.53 12.64L9.53 15.54C9.53 17.55 9.55 18.48 9.59 18.59C9.73 18.95 9.78 19.02 10.00 19.14C10.23 19.27 10.68 19.38 11.04 19.41L11.24 19.42L11.26 19.91L11.27 20.41L7.53 20.41C4.45 20.41 3.78 20.39 3.76 20.33ZM9.91 10.74C10.31 10.54 10.94 10.35 11.63 10.23C11.82 10.20 12.05 10.16 12.14 10.15C12.23 10.13 12.80 10.08 13.40 10.04C14.85 9.92 14.76 10.01 14.59 8.85C14.44 7.86 14.39 7.21 14.39 6.42C14.39 5.95 14.39 5.56 14.38 5.56C14.37 5.56 13.58 6.44 12.61 7.52C11.64 8.59 10.74 9.60 10.60 9.75C10.46 9.90 10.20 10.18 10.03 10.37C9.86 10.55 9.70 10.72 9.68 10.73C9.63 10.75 9.62 10.85 9.67 10.85C9.69 10.85 9.79 10.80 9.91 10.74Z"/>',
}
USED.push(...Object.keys(TYPE_LOGOS))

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
      .replace(
        /\s+([a-z]+[A-Z][\w]*)=/g,
        (_, attr) => ` ${attr.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)}=`,
      )
      .replace(/currentColor/g, '#000')
      .replace(/\s*\n\s*/g, ' ')
      .replace(/>\s+</g, '><')
      .trim()
  }
  return found
}

const all = {
  ...bodies('solar-icons.gen.tsx'),
  ...bodies('custom-icons.tsx'),
  ...EXTRAS,
  ...BRANDS,
  ...TYPE_LOGOS,
}

// Every symbol a type can name as `icon:<name>` (Tauri's tag symbol set),
// written as `Sym-<name>`, so a type's icon reads the same on both apps.
const symbols = join(here, '../../desktop/src/lib/tags/tag-symbol-icons.gen.tsx')
for (const [, name, jsx] of readFileSync(symbols, 'utf8').matchAll(
  /'([\w-]+)': createIcon\(\s*'[\w-]+',\s*([\s\S]*?)\s*,?\s*\),\n/g,
)) {
  if (jsx.includes('{')) continue
  const key = `Sym-${name}`
  all[key] = jsx
    .replace(/^<>|<\/>$/g, '')
    .replace(
      /\s+([a-z]+[A-Z][\w]*)=/g,
      (_, attr) => ` ${attr.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)}=`,
    )
    .replace(/currentColor/g, '#000')
    .replace(/\s*\n\s*/g, ' ')
    .replace(/>\s+</g, '><')
    .trim()
  USED.push(key)
}
const missing = USED.filter((name) => !all[name])
if (missing.length) throw new Error(`No static body for: ${missing.join(', ')}`)

rmSync(out, { recursive: true, force: true })
mkdirSync(out, { recursive: true })
writeFileSync(
  join(out, 'Contents.json'),
  JSON.stringify({ info: { author: 'xcode', version: 1 } }, null, 2) + '\n',
)

for (const name of USED) {
  for (const [suffix, stroke] of [
    ['-s', 2],
    ['', 1.5],
    ['-l', 1],
  ]) {
    const set = join(out, `${name}${suffix}.imageset`)
    mkdirSync(set)
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="${stroke}">${all[name]}</svg>\n`
    writeFileSync(join(set, `${name}${suffix}.svg`), svg)
    writeFileSync(
      join(set, 'Contents.json'),
      JSON.stringify(
        {
          images: [{ filename: `${name}${suffix}.svg`, idiom: 'universal' }],
          info: { author: 'xcode', version: 1 },
          properties: {
            'preserves-vector-representation': true,
            'template-rendering-intent': 'template',
          },
        },
        null,
        2,
      ) + '\n',
    )
  }
}
console.log(`${USED.length} icons → ${out}`)
