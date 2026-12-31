import assert from 'node:assert/strict'
import { test } from 'node:test'
import { brokenRules, classNames, compare, RULES } from './check-native-rules.mjs'

/** For each rule, code that breaks it on its first line and code that keeps it. */
const SAMPLES = {
  'silent-write': {
    broken: [
      'try? text.write(to: url, atomically: true, encoding: .utf8)',
      'try? files.moveItem(at: old, to: new)',
    ],
    kept: [
      'try text.write(to: url, atomically: true, encoding: .utf8)',
      'let text = try? vault.read(path)',
    ],
  },
  'greenwich-day': {
    broken: [
      'let day = date.formatted(.iso8601.year().month().day())',
      'let day = ISO8601DateFormatter().string(from: date).prefix(10)',
      'reader.formatOptions = [.withFullDate]',
    ],
    kept: [
      'decoder.dateDecodingStrategy = .iso8601',
      'let weeks = Calendar(identifier: .iso8601)',
      'let sent = date.formatted(.iso8601)',
      '/* ISO8601DateFormatter().string(from: date).prefix(10) */',
      'let day = CivilDay(date).stored',
      '// ISO8601DateFormatter gives the wrong day',
    ],
  },
  'textkit-1': {
    broken: ['view.layoutManager?.ensureLayout(for: container)'],
    kept: ['view.textLayoutManager?.ensureLayout(for: range)'],
  },
  'main-screen': {
    broken: ['let scale = NSScreen.main?.backingScaleFactor', 'UIScreen.main.bounds'],
    kept: ['view.window?.screen?.visibleFrame'],
  },
  'twin-keys': {
    broken: ['Dictionary(uniqueKeysWithValues: notes.map { ($0.path, $0) })'],
    kept: ['Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })'],
  },
  'late-answer': {
    broken: [
      '.task(id: path) {\n    rows = await store.rows(of: path)\n}',
      '.task(id: path) {\n    let found = await store.rows(of: path)\n    rows = found\n}',
      '.task(id: words) {\n    await store.lookup(words) { notes in\n        found = notes\n    }\n    isDone = true\n}',
    ],
    kept: [
      '.task(id: path) {\n    let found = await store.rows(of: path)\n    guard !Task.isCancelled else { return }\n    rows = found\n}',
      '.task(id: path) { rows = store.rows(of: path) }',
      '.task(id: path) { await store.load(path) }',
      '.task(id: isBusy) {\n    guard isBusy, (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }\n    isLate = true\n}',
      '.task(id: words) {\n    await store.lookup(words) { notes in\n        found = notes\n    }\n}',
    ],
  },
  'task-tuple': {
    broken: [
      'group.addTask {\n    do { return (index, .success(try await push())) } catch { return (index, .failure(error)) }\n}',
    ],
    kept: ['group.addTask { (index, await Self.answer(push)) }'],
  },
  'skipped-default': {
    broken: [
      'final class NoteTextView: HistoryTextView {\n    var laidOver: [UIView] = []\n}',
      'class HistoryTextView: UITextView {\n    private let motion = FoldMotion()\n}',
      'class HistoryTextView: UITextView {\n    var picked: Int?\n}',
      'class HistoryTextView: UITextView {\n    var picked: Int? = nil\n}',
      'class HistoryTextView: UITextView {\n    lazy var width: CGFloat = 5\n}',
      'class HistoryTextView: UITextView {\n    private var touch: (point: CGPoint, time: CFTimeInterval)?\n}',
      'final class NoteTextView: HistoryTextView {\n    private enum Key { case coming, written }\n    private var key: Key?\n}',
      'final class NoteTextView: HistoryTextView {\n    private enum Key { case coming, none }\n    private var key = Key.none\n}',
      'final class NoteTextView: HistoryTextView {\n    var shown: Panel?\n}',
    ],
    kept: [
      'final class NoteTextView: HistoryTextView {\n    var laidOver: [UIView]?\n    lazy var motion = FoldMotion()\n    var going = false\n    var top: CGFloat { 0 }\n    func draw() {\n        let rows = lines()\n    }\n}',
      'final class NoteTextView: HistoryTextView {\n    private enum Key { case none, coming, written }\n    private var key = Key.none\n    private var other: Key = .none\n}',
      'final class NoteTextView: HistoryTextView {\n    var onTap: ((CGPoint) -> Int?)?\n    var ticks: [Int: Double]?\n    var ring: UIView?\n    weak var panel: Panel?\n    var top: Int? { nil }\n    var pages: PageFill?\n    private static let keys = ["b"]\n}',
      'final class Pane: UIView {\n    var rows: [UIView] = []\n}',
    ],
  },
  'storeless-preview': {
    broken: ['row.contextMenu { menu } preview: { NotePreview(note: note) }'],
    kept: ['row.contextMenu { menu } preview: { NotePreview(note: note).environment(store) }'],
  },
  'calls-itself': {
    broken: ['static func selection() { Haptics.selection() }'],
    kept: [
      'static func selection() { UISelectionFeedbackGenerator().selectionChanged() }',
      'func open() { super.open() }',
    ],
  },
  'bare-list': {
    broken: ['List {\n    Text("One")\n}\n.listStyle(.plain)'],
    kept: ['List {\n    Text("One")\n}\n.listStyle(.plain)\n.koreList()'],
  },
  'lost-undo': {
    broken: ['view.textStorage.replaceCharacters(in: mark, with: "x")'],
    kept: [
      'view.edit(mark, "x")',
      'guard view.shouldChangeText(in: at, replacementString: piece) else { return }\nview.textStorage?.replaceCharacters(in: at, with: piece)',
      'view.textStorage.replaceCharacters(in: change.range, with: change.string)\n// Undo starts over.\nview.undoManager?.removeAllActions()',
    ],
  },
  'stale-text': {
    broken: [
      'func open() {\n    let text = view.textStorage.string\n    let words = definitions(in: text)\n    card.onEdit = { [weak view] in\n        view?.scroll(to: line(in: text))\n    }\n}',
    ],
    kept: [
      'func open() {\n    let text = view.textStorage.string\n    let words = definitions(in: text)\n    card.onEdit = { [weak view] in\n        view?.scroll(to: line(in: view.textStorage.string))\n    }\n}',
      'func open() {\n    let text = view.textStorage.string\n    find { [weak self] blocks in\n        guard self?.view.textStorage.string == text else { return }\n    }\n}',
      'func first() {\n    let text = view.textStorage.string\n}\nfunc second(text: String) {\n    run { [weak self] in self?.show(text) }\n}',
    ],
  },
  'narrow-rows': {
    broken: [
      'for row in rows(width: bounds.width, subviews: subviews) {',
      'for row in Self.rows(subviews, width: bounds.width, spacing: spacing) {',
    ],
    kept: ['for row in rows(width: proposal.width ?? bounds.width, subviews: subviews) {'],
  },
  'bare-page': {
    broken: [
      '.navigationDestination(for: NoteSummary.self) { NoteDestination(note: $0).id($0.path) }',
    ],
    kept: [
      '.navigationDestination(for: NoteSummary.self) { note in\n    NoteDestination(note: note)\n        .pageSurface()\n}',
      '.navigationDestination(for: Page.self) { page in\n    SheetPage(page)\n}',
    ],
  },
  'cut-lines': {
    broken: [
      'for try await line in bytes.lines {',
      'for try await text in out.fileHandleForReading.bytes.lines {',
    ],
    kept: ['for try await line in bytes.wireLines {', 'for line in text.lines {'],
  },
  'page-wide-selection': {
    broken: ['    @State private var blocks = BlockSelectionModel.shared'],
    kept: ['        if BlockSelectionModel.shared.active { selected } else { idle }'],
  },
  'moving-transition': {
    broken: [
      '.transition(.move(edge: .leading))',
      '.transition(.opacity.combined(with: .move(edge: .top)))',
      '.transition(\n    .opacity.combined(with: .offset(y: 8)))',
    ],
    kept: [
      '.transition(ReduceMotion.isOn ? .opacity : .move(edge: .leading))',
      '.transition(MacTokens.reduceMotion ? .opacity : .move(edge: .top))',
      '.transition(.opacity)',
    ],
  },
  'eager-share': {
    broken: ['ShareLink(item: NoteShare.text(note, in: vault), subject: Text(name)) {'],
    kept: [
      'ShareLink(item: NoteWords(note: note, vault: vault), subject: Text(name)) {',
      'ShareLink(item: file.url) {',
    ],
  },
  'tab-environment': {
    broken: [String.raw`.environment(\.editorTabActive, tab == item && scenePhase != .background)`],
    kept: [String.raw`.environment(\.tabFront, fronts[item])`],
  },
  'unmeasured-column': {
    broken: ['let host = ColumnHost(rootView: header)'],
    kept: [
      'let host = ColumnHost(rootView: ColumnFrame(column: session.columnWidth, content: header))',
    ],
  },
  'side-column': {
    broken: [
      '.frame(maxWidth: 720, alignment: .leading)\n.padding(.leading, 32)\n.frame(maxWidth: .infinity, alignment: .leading)',
      '.frame(maxWidth: 720, alignment: .leading)\n.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)',
      '.frame(maxWidth: 880, alignment: .leading)\n// Ticks animate.\n.onReceive(ticks) { _ in tick() }\n.frame(maxWidth: .infinity, alignment: .leading)',
    ],
    kept: [
      '.pageColumn(720)\n.padding(.vertical, 20)',
      '.frame(maxWidth: 480, alignment: .leading)\n.fixedSize(horizontal: false, vertical: true)',
      '.frame(maxWidth: 672, alignment: .leading)\n.frame(maxWidth: .infinity)',
    ],
  },
  'nameless-icon': {
    broken: [
      '} label: { KoreIcon(.more, size: 16) }',
      'Menu { items } label: { KoreIcon(name: "More", size: 14) }\n    .iconHelp("More")',
    ],
    kept: [
      '} label: { KoreIcon(.more, size: 16) }\n    .accessibilityLabel("More")',
      '} label: { KoreIcon(.more, size: 16); Text("More") }',
      'Menu { items } label: { KoreIcon(name: "More", spoken: "More") }\n    .iconHelp("More")',
      'Button { open() } label: { KoreIcon(name: "More", size: 14) }\n    .iconHelp("More")',
    ],
  },
  'saved-secret': {
    broken: ['SecureField("Token", text: $token)\n    .textContentType(.oneTimeCode)'],
    kept: ['SecureField("Token", text: $token)\n    .secretField()\n    .submitLabel(.go)'],
  },
}

function rulesBrokenBy(source) {
  return brokenRules('Page.swift', source, new Set(['FoldMotion', 'PageFill'])).map(
    ({ rule }) => rule,
  )
}

test('every rule has its samples', () => {
  assert.deepEqual(Object.keys(SAMPLES).sort(), Object.keys(RULES).sort())
})

for (const [rule, { broken, kept }] of Object.entries(SAMPLES)) {
  test(`${rule}: finds what breaks it and nothing else`, () => {
    for (const source of broken) assert.deepEqual(rulesBrokenBy(source), [rule], source)
    for (const source of kept) assert.deepEqual(rulesBrokenBy(source), [], source)
  })
}

test('classes are read from the code, not from its comments', () => {
  assert.deepEqual(
    classNames([
      '@MainActor final class PageFill: NSObject {\n}\n// class Old {\nstruct Place {}',
      'class func make() {}\npublic class Panel {}',
    ]),
    new Set(['PageFill', 'Panel']),
  )
})

test('the file that is home to a rule may use what it wraps', () => {
  assert.deepEqual(brokenRules('Vault/CivilDay.swift', SAMPLES['greenwich-day'].broken[1]), [])
})

test('a file may keep what it had, never add to it, and a new file starts at none', () => {
  const found = { 'twin-keys': { 'Old.swift': [3], 'Same.swift': [1, 9], 'New.swift': [5] } }
  const { over, left, stale } = compare(found, {
    'twin-keys': { 'Old.swift': 2, 'Same.swift': 1, 'Gone.swift': 4 },
  })
  assert.deepEqual(
    over.map(({ file }) => file),
    ['Same.swift', 'New.swift'],
  )
  assert.deepEqual(left, { 'twin-keys': { 'Old.swift': 1, 'Same.swift': 1 } })
  assert.equal(stale, true)
  assert.equal(
    compare({ 'twin-keys': { 'Old.swift': [3] } }, { 'twin-keys': { 'Old.swift': 1 } }).stale,
    false,
  )
})
