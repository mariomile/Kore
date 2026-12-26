import AppKit

/// Kore as a plugin archive for ChatGPT (Plugins, Add, Upload plugin archive):
/// its name, its logo and this Kore Cloud's link, so nothing is typed there.
/// The archive holds no key: ChatGPT asks to be let in as any other app does.
enum ChatGPTPlugin {
    static let fileName = "Kore.zip"

    static let setup = AgentDestination.Setup(
        button: "Save plugin and open ChatGPT", opens: AgentDestination.chatGPTPlugins,
        steps: ["In Plugins, press Add, then Upload plugin archive, and pick \(fileName).", "Press Connect, then tap the number in Kore."])

    /// Saves the archive for `link` in `folder`, beside whatever is there
    /// already, and says where.
    static func save(link: String, logo: Data, in folder: URL) throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("kore-plugin-\(UUID().uuidString)")
        defer { try? files.removeItem(at: work) }
        let root = work.appendingPathComponent("kore")
        try files.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try json(manifest).write(to: root.appendingPathComponent("plugin.json"))
        try json(["mcpServers": ["kore": ["type": "http", "url": link]]]).write(to: root.appendingPathComponent("mcp.json"))
        try logo.write(to: root.appendingPathComponent("assets/logo.png"))

        let archive = work.appendingPathComponent(fileName)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        // Without the parent, as ChatGPT reads plugin.json at the archive's root.
        zip.arguments = ["-c", "-k", "--norsrc", root.path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }

        let saved = free(fileName, in: folder)
        try files.copyItem(at: archive, to: saved)
        return saved
    }

    /// Kore's app icon as the PNG the archive carries.
    @MainActor static var logo: Data? {
        guard let image = NSImage(named: "KoreLogo")?.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:])
    }

    /// Kore.zip, or Kore 2.zip when that name is taken.
    private static func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var next = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(next).\(type)")
            next += 1
        }
        return url
    }

    private static func json(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static var manifest: [String: Any] {
        [
            "name": "kore",
            "version": "1.0.0",
            "description": "Search, read and write the notes in your Kore vault.",
            "author": ["name": "Kore", "url": "https://getkore.xyz"],
            "homepage": "https://getkore.xyz",
            "extensions": ["com.openai": ["interface": [
                "displayName": "Kore",
                "shortDescription": "Your notes and memory",
                "longDescription": "Search, read and write the notes in your Kore vault, through your own Kore Cloud. Notes marked private never leave your devices.",
                "developerName": "Kore",
                "category": "Productivity",
                "websiteURL": "https://getkore.xyz",
                "composerIcon": "./assets/logo.png",
                "logo": "./assets/logo.png",
            ]]],
        ]
    }
}
