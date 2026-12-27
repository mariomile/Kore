import AVFoundation

extension VaultMedia {
    /// A video's height over its width, from its track, so a portrait clip
    /// stays portrait; nil when the file has no picture to read.
    static func videoRatio(_ url: URL) async -> CGFloat? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let shown = size.applying(transform)
        return shown.width == 0 ? nil : abs(shown.height) / abs(shown.width)
    }
}
