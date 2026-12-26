import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers
import WebKit

/// One open live page: its web view behind every lock, the door it asks
/// through, and what becomes of it. The same on the Mac and the iPhone; each
/// app draws around it.
///
/// Nothing here runs for a page that is not open, and an open one is only
/// told of changes while it is seen.
@MainActor @Observable final class LivePageHost: NSObject {
    enum Phase: Equatable {
        case opening
        case shown
        case stopped
    }

    private(set) var phase = Phase.opening
    /// Its first words are in, and from here on it can be stuck; what comes
    /// before is the device's own time, and can be long on a busy one.
    @ObservationIgnored private(set) var hasBegun = false
    /// The page's own error, shown over what it managed to draw.
    private(set) var failure: LivePageFailure?
    /// What it last said of itself.
    @ObservationIgnored private(set) var summary: LivePageSummary?
    let html: String
    @ObservationIgnored let url = LivePageFrame.address()
    @ObservationIgnored let view: WKWebView
    @ObservationIgnored let door: LivePageDoor
    /// Shows a note at a place in its text; true when it stands beside the page.
    @ObservationIgnored var show: (_ path: String, _ at: Int, _ follow: Bool) -> Bool = { _, _, _ in false }
    /// Carries out a change, true when the note did change; nil while the
    /// person lets the page only read.
    @ObservationIgnored var act: (@MainActor (LivePageAct) async -> Bool)? {
        didSet {
            // One not loaded yet starts with it (`load`).
            guard (oldValue == nil) != (act == nil), view.url != nil else { return }
            view.evaluateJavaScript("\(LivePageFrame.acts(act != nil));\(LivePageFrame.changed)", in: nil, in: .page) { _ in }
        }
    }
    /// It hung or used too much memory. Whoever holds this host lets go of
    /// it: only then does its process end (`deinit`).
    @ObservationIgnored var stopped: () -> Void = {}

    @ObservationIgnored private var theme: LivePageFrame.Theme
    @ObservationIgnored private let asks = DispatchQueue(label: "app.kore.live-page", qos: .userInitiated)
    @ObservationIgnored private var asking = 0
    @ObservationIgnored private var stamp: String? {
        didSet {
            isReading = stamp.map(LivePageDoor.isReading) ?? true
        }
    }
    /// The vault is still being read: what stands is not all of it.
    private(set) var isReading = true
    /// Longer than an image can show (`LivePageFormat.longestImage`).
    private(set) var isLong = false
    /// How wide it was when its length was taken; nil when that is due.
    @ObservationIgnored private var measuredAt: CGFloat?
    /// The private notes there were before its first answer: with others by
    /// now, one of them may be on the page (`mayHoldPrivate`).
    @ObservationIgnored private var privacy: String?
    @ObservationIgnored private var today = NoteTemplates.isoDay(Date())
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var changedMeanwhile = false
    /// Its document is in, and it has asked nothing more since.
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored let memory: LivePageMemory
    /// It opened well, and this version of it is kept.
    @ObservationIgnored private var isKept = false
    /// What it shows is not in its kept picture yet.
    @ObservationIgnored private var isPictureDue = false
    @ObservationIgnored private var pictureFrom = Date.distantPast
    /// The press a hand last touched the page with, and when (`LivePageFrame.hand`).
    /// One that only just began, and may go on to scroll, is not here yet.
    @ObservationIgnored private var touch = (press: 0, at: Date.distantPast)
    /// What it was on, in the view.
    @ObservationIgnored private(set) var touchedBox = CGRect.zero
    /// Presses so far, and the last one that changed a note: one press, one change.
    @ObservationIgnored private var press = 0
    @ObservationIgnored private var spent = 0
    @ObservationIgnored private let changes: LivePageManifest.Changes
    @ObservationIgnored private var isPainted = false
    /// Looks since the page last answered one.
    @ObservationIgnored private var silent = 0

    /// Answers given since the last beat, and the seconds they took.
    @ObservationIgnored private var answers = 0
    @ObservationIgnored private var answering = 0.0
    /// Beats in a row that it asked without rest.
    @ObservationIgnored private var runaway = 0

    /// A page that asks more than this between two beats, or keeps Kore
    /// answering for more seconds than this, time after time, is a loop.
    private static let answersPerBeat = 60, answeringPerBeat = 1.0
    /// More questions than this at once is a page gone wrong.
    private static let asksLimit = 32
    /// What each further answer waits for once a page asks without rest: left
    /// to itself it would fill the main thread until `beat` stops it.
    private static let breather = Duration.milliseconds(100)
    /// The picture is taken again at most this often.
    private static let pictureEvery: TimeInterval = 10
    /// Where Kore's own scripts run: on the same page, out of its reach.
    private static let world = WKContentWorld.defaultClient
    private static let prelude = Bundle.main.url(forResource: "live-page", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    /// With a `rehearsal` it is only tried: nobody sees it, and nothing of it is kept.
    init(html: String, manifest: LivePageManifest, root: URL, index: VaultIndex, memory: LivePageMemory, theme: LivePageFrame.Theme, rehearsal: LivePageRehearsal? = nil) {
        self.html = html
        self.memory = memory
        self.theme = theme
        changes = manifest.changes
        door = LivePageDoor(root: root, index: index, reads: manifest.reads, changes: changes, rehearsal: rehearsal)
        let settings = Self.configuration(LivePageScheme(url: url, html: html))
        // Out of a window a page sleeps, unless told not to.
        if rehearsal != nil { settings.preferences.inactiveSchedulingPolicy = .none }
        view = WKWebView(frame: .zero, configuration: settings)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsLinkPreview = false
        view.allowsBackForwardNavigationGestures = false
        #if os(macOS)
        view.allowsMagnification = false
        #endif
        let ear = LivePageEar(self), content = view.configuration.userContentController
        content.addScriptMessageHandler(ear, contentWorld: .page, name: "kore")
        content.add(ear, contentWorld: Self.world, name: "hand")
        Task { await load() }
    }

    /// WebKit waits for a closed page to say goodbye before it ends the
    /// page's process. One stuck in a loop never does, and would keep a core
    /// busy until Kore quits, so on the Mac Kore ends the process itself.
    /// WebKit has only a private call for that, which an iPhone app may not
    /// use: there such a page stands still once Kore leaves the screen.
    /// No page is slower to open for it: each has a process of its own.
    deinit {
        #if os(macOS)
        Task { @MainActor [view] in
            let end = NSSelectorFromString("_killWebContentProcessAndResetState")
            if view.responds(to: end) { view.perform(end) }
        }
        #endif
    }

    /// Nothing kept, and any request that got this far goes to a proxy that
    /// is not there, names to look up included.
    private static let store: WKWebsiteDataStore = {
        let made = WKWebsiteDataStore.nonPersistent()
        var nowhere = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 1))
        nowhere.allowFailover = false
        made.proxyConfigurations = [nowhere]
        return made
    }()

    private static func configuration(_ page: LivePageScheme) -> WKWebViewConfiguration {
        let made = WKWebViewConfiguration()
        made.setURLSchemeHandler(page, forURLScheme: LivePageFrame.scheme)
        made.websiteDataStore = store
        // The only switch that turns WebRTC off.
        made.defaultWebpagePreferences.isLockdownModeEnabled = true
        made.preferences.javaScriptCanOpenWindowsAutomatically = false
        made.preferences.inactiveSchedulingPolicy = .suspend
        made.mediaTypesRequiringUserActionForPlayback = .all
        made.allowsAirPlayForMediaPlayback = false
        return made
    }

    private static var blockList: WKContentRuleList?

    /// Without the block list there is no page.
    private func load() async {
        if Self.blockList == nil {
            Self.blockList = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "kore-live-page", encodedContentRuleList: LivePageFrame.blockList)
        }
        guard let list = Self.blockList else { stop(); return }
        let content = view.configuration.userContentController
        content.add(list)
        content.addUserScript(WKUserScript(source: theme.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        content.addUserScript(WKUserScript(source: LivePageFrame.hand, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        content.addUserScript(WKUserScript(source: Self.prelude, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // Tried as it will stand once the person lets it act.
        let isActing = door.rehearsal == nil ? act != nil : !changes.isEmpty
        content.addUserScript(WKUserScript(source: LivePageFrame.acts(isActing), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        asks.async { [door] in
            let now = try? door.stamp(), privacy = try? door.privacy()
            Task { @MainActor in (self.stamp, self.privacy) = (now, privacy) }
        }
        view.load(URLRequest(url: url))
    }

    func follow(_ theme: LivePageFrame.Theme) {
        guard theme != self.theme else { return }
        self.theme = theme
        pictureIsDue()
        run(theme.script)
    }

    /// The note this page opened beside itself was closed.
    func noteClosed() { run(LivePageFrame.closed) }

    private func run(_ script: String) { view.evaluateJavaScript(script, in: nil, in: Self.world) { _ in } }

    // MARK: While it is seen

    /// It has all the answers it asked for.
    var isAtRest: Bool { phase == .shown && asking == 0 }

    /// What passes now passes on its own account, and not while Kore opens it
    /// or gathers what it asked. One that asked more than a page does between
    /// two beats is no longer waited for.
    var isItsTurn: Bool { hasBegun && (asking == 0 || answers > Self.answersPerBeat) }

    /// Runs Kore's own script on the page, out of its reach.
    func measure(_ script: String, _ done: @escaping @MainActor (Any?) -> Void) {
        view.evaluateJavaScript(script, in: nil, in: Self.world) { done(try? $0.get()) }
    }

    /// Notes changed somewhere: the page hears of it when one it reads did,
    /// at most once a second.
    func notesChanged() {
        guard phase == .shown else { return }
        guard !isChecking, !isCovered else { changedMeanwhile = true; return }
        (isChecking, changedMeanwhile) = (true, false)
        asks.async { [door] in
            let now = try? door.stamp()
            Task { @MainActor in
                let day = NoteTemplates.isoDay(Date())
                if now != self.stamp || day != self.today {
                    (self.stamp, self.today) = (now, day)
                    self.pictureIsDue()
                    self.run(LivePageFrame.changed)
                }
                try? await Task.sleep(for: .seconds(1))
                self.isChecking = false
                if self.changedMeanwhile { self.notesChanged() }
            }
        }
    }

    /// Called every couple of seconds while the page is on screen: is it still
    /// there? One stuck in a loop answers nothing, and is let go; one that
    /// answers and stands well is kept, with its picture.
    func beat() {
        guard phase != .stopped, !isCovered else { return }
        let isBusy = (answers > Self.answersPerBeat || answering > Self.answeringPerBeat) && !(stamp != nil && isReading)
        runaway = isBusy ? runaway + 1 : 0
        (answers, answering) = (0, 0)
        guard silent < 4, runaway < 4 else { stop(); return }
        if hasBegun { silent += 1 }
        view.evaluateJavaScript("scrollY", in: nil, in: Self.world) { [weak self] result in
            guard let self else { return }
            silent = 0
            guard phase == .shown, failure == nil, asking == 0 else { return }
            if !isKept {
                isKept = true
                asks.async { [memory, html] in memory.opened(html) }
            }
            takeLength()
            // Only its top: that is where the page opens.
            if case .success(let scroll) = result, (scroll as? Double) == 0 { takePicture() }
        }
        if changedMeanwhile || isReading || today != NoteTemplates.isoDay(Date()) { notesChanged() }
    }

    /// Its window is minimised or under others, or Kore is not on screen:
    /// nothing is refreshed for no one, and nothing it leaves unanswered
    /// tells of the page.
    var isCovered: Bool {
        #if os(macOS)
        view.window.map { !$0.occlusionState.contains(.visible) } ?? false
        #else
        UIApplication.shared.applicationState == .background
        #endif
    }

    private func stop() {
        guard phase != .stopped else { return }
        phase = .stopped
        settling?.cancel()
        stopped()
    }

    /// Shown once its first answers are on screen, so that the picture gives
    /// way to the page and not to a blank; a page that never stops asking
    /// shows after a second all the same.
    private func settle() {
        guard phase == .opening, settling == nil else { return }
        settling = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                if asking == 0 { break }
            }
            await self?.paint()
            guard let self, !Task.isCancelled, phase == .opening else { return }
            settling = nil
            pictureIsDue()
            phase = .shown
            // Something may have changed since its first answers.
            notesChanged()
        }
    }

    /// Waits for the page to paint what it holds: the second frame from now
    /// begins once the first is out. None comes while nobody can see it, so
    /// not for longer than half a second.
    private func paint() async {
        guard view.window != nil else { return }
        isPainted = false
        view.callAsyncJavaScript("await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))", in: nil, in: Self.world) { [weak self] _ in
            self?.isPainted = true
        }
        for _ in 0..<50 where !isPainted && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Its picture

    /// What it shows changed: a new picture, once it has had time to draw.
    private func pictureIsDue() {
        (isPictureDue, measuredAt) = (true, nil)
        pictureFrom = max(pictureFrom, Date(timeIntervalSinceNow: 1))
    }

    private func takePicture() {
        guard isPictureDue, pictureFrom < Date(), let drawn = stamp else { return }
        (isPictureDue, pictureFrom) = (false, Date(timeIntervalSinceNow: Self.pictureEvery))
        let isDark = theme.isDark, width = Int(view.bounds.width)
        view.takeSnapshot(with: nil) { [memory, door, asks] image, _ in
            #if os(macOS)
            let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #else
            let picture = image?.cgImage
            #endif
            guard let picture else { return }
            asks.async {
                // Notes changed since it was drawn, one made private perhaps:
                // this is no picture of the vault as it is.
                guard let privacy = try? door.privacy(), let data = LivePagePicture.data(picture), (try? door.stamp()) == drawn else { return }
                memory.keep(picture: data, LivePageMemory.Frame(isDark: isDark, width: width, privacy: privacy))
            }
        }
    }

    /// The page as it last stood at this width, unless the notes it may hold
    /// have since been made private.
    func lastPicture(width: Int) async -> CGImage? {
        let isDark = theme.isDark
        return await withCheckedContinuation { [memory, door, asks] done in
            asks.async {
                let kept = (try? door.privacy()).flatMap { memory.picture(LivePageMemory.Frame(isDark: isDark, width: width, privacy: $0)) }
                done.resume(returning: kept.flatMap(LivePagePicture.image))
            }
        }
    }

    // MARK: Its files

    private static let snapshot = Bundle.main.url(forResource: "live-page-snapshot", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    /// Whether it is too long for an image. It looks at every part of the
    /// page, so only when something may have changed.
    private func takeLength() {
        let width = view.bounds.width
        guard measuredAt != width else { return }
        measuredAt = width
        measure(LivePageFrame.length) { [weak self] length in
            self?.isLong = (length as? Double ?? 0) > LivePageFormat.longestImage
        }
    }

    private final class Answer { var result: Result<Any, Error>? }

    /// The page as it is drawn. Fails when it does not come to rest in time,
    /// or answers nothing: one that hangs is held no longer than that.
    func snapshot(title: String, line: String, light: LivePageFrame.Theme, dark: LivePageFrame.Theme) async throws -> LivePageSnapshot {
        let words: [String: Any] = ["title": title, "line": line, "light": light.declarations, "dark": dark.declarations, "isDark": theme.isDark]
        // One that is only opening needs what a page needs to open.
        let end = Date(timeIntervalSinceNow: phase == .opening ? 30 : 8)
        var answer: Answer?
        while Date() < end, phase != .stopped, failure == nil {
            if let result = answer?.result { return try LivePageSnapshot(result.get()) }
            if answer == nil, isAtRest, !isReading {
                await paint()
                if isAtRest, !isReading {
                    let asked = Answer()
                    answer = asked
                    view.callAsyncJavaScript(Self.snapshot, arguments: words, in: nil, in: Self.world) { asked.result = $0 }
                }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw LivePageSnapshot.Failure.notStill
    }

    /// A note was made private since this page opened. What it showed then,
    /// or keeps to itself, is not known here: only a page opened again is
    /// sure to hold nothing of it.
    func mayHoldPrivate() async -> Bool {
        let now = await withCheckedContinuation { [door, asks] done in asks.async { done.resume(returning: try? door.privacy()) } }
        return now == nil || now != privacy
    }

    // MARK: The hand

    fileprivate func felt(_ message: Any) {
        guard let message = message as? [String: Any], let box = message["box"] as? [Double], box.count == 4 else { return }
        if message["begins"] as? Bool == true { press += 1 }
        if message["isTouch"] as? Bool == true { touch = (press, Date()) }
        touchedBox = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
    }

    /// What was changed from the page now. After the questions before it, and
    /// off the main thread: the door is busy for as long as an answer takes.
    func acted(_ deeds: [LivePageDeed]) { asks.async { [door] in door.acted(deeds) } }

    // MARK: Questions

    fileprivate func asked(_ json: String, _ reply: @escaping @MainActor (Any?, String?) -> Void) {
        guard asking < Self.asksLimit else {
            answers += 1
            Task {
                try? await Task.sleep(for: Self.breather)
                reply(LivePageDoor.json(refusing: .malformed("too many questions at once")), nil)
            }
            return
        }
        asking += 1
        let today = NoteTemplates.isoDay(Date())
        // Kore's own look at the hand, not the page's word for it; now, since
        // the question may wait its turn.
        let hand = touch.at.timeIntervalSinceNow > -1 ? touch.press : nil
        // No question holds the host: a page that always has one open would
        // go on for good after Kore let go of it.
        asks.async { [weak self, door] in
            let began = Date()
            let answer = door.reply(to: json, today: today)
            let took = Date().timeIntervalSince(began)
            Task { @MainActor [weak self] in
                if self.map({ $0.answers > Self.answersPerBeat }) == true { try? await Task.sleep(for: Self.breather) }
                guard let self else { reply(nil, "Kore closed this page"); return }
                self.asking -= 1
                self.answers += 1
                self.answering += took
                reply(await self.act(on: answer, by: hand), nil)
            }
        }
    }

    /// `hand`: the press the question came from, nil when from none.
    private func act(on answer: LivePageDoor.Reply, by hand: Int?) async -> String {
        switch answer {
        case .data(let json):
            // What was missing is back; if it is not, the page says so again.
            if failure?.isRefusal == true { failure = nil }
            return json
        case .refused(let json): return json
        case .summary(let summary):
            self.summary = summary
            if door.rehearsal == nil {
                asks.async { [memory, door] in if let look = try? door.look(day: NoteTemplates.isoDay(Date())) { memory.keep(summary, look) } }
            }
            return "{}"
        case .open(let path, let at, let follow):
            guard hand != nil else { return LivePageDoor.json(refusing: .malformed("a note opens only from a tap or a key")) }
            return LivePageDoor.Reply.opened(beside: show(path, at, follow))
        case .act(let change):
            guard let hand, hand != spent else { return LivePageDoor.json(refusing: .malformed("a note changes only from a tap or a key, once for each")) }
            guard let act else { return LivePageDoor.Reply.acted(false) }
            spent = hand
            return LivePageDoor.Reply.acted(await act(change))
        case .failed(let failure):
            if self.failure == nil { self.failure = failure }
            return "{}"
        }
    }
}

extension LivePageHost: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url == url && action.targetFrame?.isMainFrame == true && action.navigationType != .linkActivated ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.response.url == url && response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { hasBegun = true }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { settle() }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { stop() }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

/// The controller keeps its handlers for as long as the view: this one does
/// not keep the host.
private final class LivePageEar: NSObject, WKScriptMessageHandlerWithReply, WKScriptMessageHandler {
    private weak var host: LivePageHost?
    init(_ host: LivePageHost) { self.host = host }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let host, message.frameInfo.isMainFrame, let json = message.body as? String else { replyHandler(nil, "Kore takes no such message"); return }
        host.asked(json, replyHandler)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { host?.felt(message.body) }
}

/// Serves the page, and nothing else, at its one address.
private final class LivePageScheme: NSObject, WKURLSchemeHandler {
    private let url: URL
    private let body: Data
    init(url: URL, html: String) { (self.url, body) = (url, Data(html.utf8)) }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard task.request.url == url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: LivePageFrame.headers) else {
            task.didFailWithError(URLError(.unsupportedURL)); return
        }
        task.didReceive(response)
        task.didReceive(body)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// A page's picture as a file.
enum LivePagePicture {
    static func data(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    /// Read whole here, off the main thread, not at its first drawing.
    static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
    }
}
