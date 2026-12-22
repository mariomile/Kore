import AppKit

/// What a note does with its YouTube videos (Tauri's youtube-previews.tsx):
/// it writes the moments they save and plays from the ones its links name.
extension MacNoteTextView {
    /// Writes the moment `seconds` of the video `block` shows under it, the
    /// caret after it, ready for a few words.
    func saveMoment(_ seconds: Int, of block: MacEmbedBlock) {
        guard isEditable, let id = block.video?.id, let start = start(where: { $0 === block })?.at else { return }
        let text = string as NSString
        let line = text.paragraphRange(for: NSRange(location: start, length: 0))
        let landing = LinkLooks.momentInsertion(in: text, after: line, id: id)
        let moment = landing.prefix + LinkLooks.momentLine(id: id, seconds: seconds)
        window?.makeFirstResponder(self)
        type(moment, in: NSRange(location: landing.at, length: 0), caret: landing.at + (moment as NSString).length)
        scrollRangeToVisible(selectedRange())
    }

    /// Plays the video a pressed link names from its second: the one already
    /// playing seeks, wherever it plays; else the one this note shows starts.
    /// False opens the link.
    func playMoment(_ url: URL) -> Bool {
        let address = url.absoluteString
        guard let id = LinkIDs.youtube(address) else { return false }
        let seconds = LinkLooks.moment(address)?.seconds ?? 0
        if let playing = MacVideoCard.playing(id) {
            playing.seek(seconds)
            return true
        }
        guard let block = start(where: { $0.video?.id == id })?.block, let card = embedView(for: block) as? MacVideoCard else { return false }
        // Not laid over its line yet: it starts out of sight, docked.
        if card.frame.isEmpty { card.isHidden = true }
        card.play(from: seconds)
        return true
    }
}
