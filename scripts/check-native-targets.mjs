// What each Kore Native target compiles, read from its project.yml, without a
// Mac: Xcode refuses a file listed twice, two files of one name and a type
// whose file the target leaves out, and says so only after a slow Mac build.
//
//   node scripts/check-native-targets.mjs
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { basename, dirname, join, normalize } from 'node:path'
import { pathToFileURL } from 'node:url'

const PROJECTS = ['apps/ios-native/project.yml', 'apps/macos-native/project.yml']

/** Where both apps declare their types. */
const HOMES = ['KoreNative', 'KoreWidgets', 'KoreShare'].map(
  (folder) => `apps/ios-native/${folder}`,
)
HOMES.push('apps/macos-native/KoreMac')

/** The targets of a project.yml: name, sources, and the targets they build on. */
export function targetsIn(yaml) {
  const targets = []
  let target = null
  let list = null
  let excludes = false
  const names = (text) => [...text.matchAll(/[\w+*.-]+/g)].map(([name]) => name)
  for (const raw of yaml
    .slice(yaml.search(/^targets:/m))
    .split('\n')
    .slice(1)) {
    const line = raw.replace(/(^|\s)#.*$/, '')
    if (line.trim() === '') continue
    if (/^\S/.test(line)) break
    const source = list === 'sources' ? target.sources.at(-1) : undefined
    let match
    if ((match = /^ {2}(\w+):$/.exec(line))) {
      targets.push((target = { name: match[1], sources: [], needs: [] }))
      list = null
    } else if (excludes) {
      source.excludes.push(...names(line))
      excludes = !line.includes(']')
    } else if ((match = /^ {4}(\w+):/.exec(line))) {
      list = match[1]
    } else if (list === 'sources' && (match = /^ {6}- (?:path: )?(\S+)$/.exec(line))) {
      target.sources.push({ path: match[1], excludes: [], optional: false })
    } else if (list === 'dependencies' && (match = /^ {6}- target: (\w+)$/.exec(line))) {
      target.needs.push(match[1])
    } else if (source && (match = /^ {8}excludes:(.*)$/.exec(line))) {
      source.excludes.push(...names(match[1]))
      excludes = !match[1].includes(']')
    } else if (source && /^ {8}optional: true$/.test(line)) {
      source.optional = true
    }
  }
  return targets
}

function swiftFilesUnder(path) {
  if (!statSync(path).isDirectory()) return path.endsWith('.swift') ? [path] : []
  return readdirSync(path).flatMap((name) => swiftFilesUnder(join(path, name)))
}

/** The Swift files a target compiles, and the paths it lists that don't exist. */
export function filesOf(target, root) {
  const files = []
  const absent = []
  for (const { path, excludes, optional } of target.sources) {
    const at = normalize(join(root, path))
    if (!existsSync(at)) {
      if (!optional) absent.push(at)
      continue
    }
    files.push(...swiftFilesUnder(at).filter((file) => !excludes.includes(basename(file))))
  }
  return { files, absent }
}

/** The conditions that tell the two apps apart; any other holds in both. */
const holdsOnMac = new Map([
  ['KORE_MAC', true],
  ['os(macOS)', true],
  ['canImport(AppKit)', true],
  ['!KORE_MAC', false],
  ['!os(macOS)', false],
  ['os(iOS)', false],
  ['canImport(UIKit)', false],
])

/** The code a text holds in `\(…)`, itself without text. */
const INSIDE = /\\\(((?:[^()"]|\((?:[^()"]|\([^()"]*\))*\))*)\)/g

/** Swift with its quoted text emptied: the code inside `\(…)` stays, between two texts. */
function withoutText(source) {
  const next = source
    .replaceAll(/"""[\s\S]*?"""/g, (text) =>
      ['0', ...[...text.matchAll(INSIDE)].map(([, code]) => `(${code})`)].join(' '),
    )
    .replaceAll(INSIDE, '" ($1) "')
    .replaceAll(/"(?:\\[^(]|[^"\\\n])*"/g, '0')
  return next === source ? source : withoutText(next)
}

/** Swift without comments, text in quotes, and what the other app compiles. */
export function compiled(source, isMac) {
  const lines = []
  const open = []
  const bare = withoutText(source)
    .replaceAll(/\/\/[^\n]*/g, '')
    .replaceAll(/\/\*[\s\S]*?\*\//g, '')
  for (const line of bare.split('\n')) {
    const condition = /^\s*#(if|elseif|else|endif)\b\s*(.*)$/.exec(line)
    if (!condition) {
      if (open.every((branch) => branch.on)) lines.push(line)
      continue
    }
    const [, word, test] = condition
    const holds = (holdsOnMac.get(test.trim()) ?? isMac) === isMac
    if (word === 'endif') open.pop()
    else if (word === 'if') open.push({ on: holds, met: holds })
    else {
      const branch = open.at(-1)
      branch.on = !branch.met && (word === 'else' || holds)
      branch.met ||= branch.on
    }
  }
  return lines.join('\n')
}

/** The names of the types that `code` declares at its top level. */
export function declared(code) {
  const kinds = 'struct|class|enum|actor|protocol|typealias'
  const start = new RegExp(
    String.raw`^(?:@\w+(?:\([^)\n]*\))? +|final +|public +|indirect +|nonisolated +)*(?:${kinds}) +([A-Z]\w*)`,
    'gm',
  )
  return [...code.matchAll(start)].map((match) => match[1])
}

/**
 * Names that one block of `code` declares twice: what a merge leaves when both
 * sides brought the same piece.
 */
export function twins(code) {
  const found = []
  const seen = new Set()
  const around = []
  for (const [index, line] of code.split('\n').entries()) {
    if (line.trim() === '' || /^\s*[})\]]/.test(line)) continue
    const depth = line.search(/\S/)
    while (around.length > 0 && around.at(-1).depth >= depth) around.pop()
    const parent = around.at(-1)
    around.push({ depth, line, index })
    if (parent && !/^\s*(?:[@\w()]+ +)*(?:struct|class|enum|actor|extension) /.test(parent.line))
      continue
    const member =
      /^\s*(?:@\w+(?:\([^)]*\))? +|\w+(?:\(set\))? +)*(?:(?:var|let) +\w+|(?:func |init\()[^{]*(?=\{))/.exec(
        line,
      )
    if (!member) continue
    const name = /(?:\bstatic +)?(?:var|let|func|init)\b.*$/
      .exec(member[0])[0]
      .trim()
      .replace(/\blet\b/, 'var')
    const key = `${parent?.index}${name}`
    if (seen.has(key)) found.push(name)
    seen.add(key)
  }
  return found
}

/** What would stop the targets of one project.yml from compiling. */
export function faults(project, typeHomes = HOMES) {
  const root = dirname(project)
  const isMac = root.endsWith('macos-native')
  const targets = targetsIn(readFileSync(project, 'utf8')).map((target) => ({
    ...target,
    ...filesOf(target, root),
  }))
  const codes = new Map()
  const code = (file) => {
    if (!codes.has(file)) codes.set(file, compiled(readFileSync(file, 'utf8'), isMac))
    return codes.get(file)
  }
  const everywhere = typeHomes.flatMap((folder) =>
    existsSync(folder) ? swiftFilesUnder(folder) : [],
  )
  const homes = new Map()
  for (const file of everywhere) for (const type of declared(code(file))) homes.set(type, file)

  return targets.flatMap(({ name, files, absent, needs }) => {
    const found = absent.map((path) => `${name} lists ${path}, which doesn't exist`)
    // Also when this file can't read how the project writes its sources.
    if (files.length === 0) found.push(`${name} has no Swift file that this check can find`)
    const seen = new Map()
    for (const file of files) {
      const twin = seen.get(basename(file))
      if (twin === file) found.push(`${name} lists ${file} twice`)
      else if (twin) found.push(`${name} has two files of one name: ${twin} and ${file}`)
      seen.set(basename(file), file)
    }
    const owners = new Map()
    for (const file of new Set(files)) {
      found.push(
        ...twins(code(file)).map((line) => `${name} compiles ${file}, which says twice: ${line}`),
      )
      for (const type of declared(code(file))) {
        if (owners.has(type))
          found.push(`${name} has two types ${type}: ${owners.get(type)} and ${file}`)
        owners.set(type, file)
      }
    }
    const reachable = new Set([
      ...files,
      ...targets.filter((target) => needs.includes(target.name)).flatMap((target) => target.files),
    ])
    const here = new Set(
      [...reachable].flatMap((file) =>
        [
          ...code(file).matchAll(
            /\b(?:struct|class|enum|actor|protocol|typealias|case|associatedtype) +([A-Z]\w*)|[<,] *([A-Z]\w*) *[:,>]/g,
          ),
        ].map((match) => match[1] ?? match[2]),
      ),
    )
    for (const file of files) {
      for (const [, type] of code(file).matchAll(/(?<![.\w])([A-Z]\w*)\b(?!:)/g)) {
        if (homes.has(type) && !here.has(type)) {
          found.push(`${name} compiles ${file}, which needs ${type} from ${homes.get(type)}`)
          here.add(type)
        }
      }
    }
    return found
  })
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const found = PROJECTS.flatMap((project) => faults(project))
  for (const fault of found) console.error(fault)
  if (found.length > 0) process.exit(1)
  console.log('check-native-targets: every target has its files, once each.')
}
