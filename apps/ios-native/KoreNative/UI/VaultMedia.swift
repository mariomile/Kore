import AVFoundation

/// Which vault files draw inline in a note, as D/editor/vault-media.tsx
/// (core's `vaultMediaKind`): a video or audio file plays in the note, a
/// PDF shows its first page. Anything else stays a file card.
enum VaultMedia {
    enum Kind { case video, audio, pdf }

    static func kind(_ path: String) -> Kind? {
        let file = path.split(whereSeparator: { "?#".contains($0) }).first.map(String.init) ?? path
        switch (file as NSString).pathExtension.lowercased() {
        case "mp4", "m4v", "mov", "webm": return .video
        case "mp3", "m4a", "aac", "wav", "flac": return .audio
        case "pdf": return .pdf
        default: return nil
        }
    }

    /// The file's name without its folder or `.pdf`: what a PDF card is titled
    /// (core's `pdfDisplayName`).
    static func pdfName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        return name.lowercased().hasSuffix(".pdf") && !stem.isEmpty ? stem : name
    }

    /// A video's height over its width, from its track, so a portrait clip
    /// stays portrait; nil when the file has no picture to read.
    static func videoRatio(_ url: URL) async -> CGFloat? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let shown = size.applying(transform)
        return shown.width == 0 ? nil : abs(shown.height) / abs(shown.width)
    }
}
