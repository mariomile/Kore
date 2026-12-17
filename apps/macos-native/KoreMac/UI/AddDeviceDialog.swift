import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Add iPhone, as Kore's AddDeviceDialog (sync-overview.tsx): a fresh
/// single-use code as a QR code the iPhone's camera opens in Kore, the same
/// link to copy, and once the new device shows up in the list, that it is in.
struct AddDeviceDialog: View {
    let owner: KoreAppCloud.Owner
    let cloud: KoreCloudSync
    /// The devices there were when the dialog opened, to spot the new one.
    let known: Set<String>
    let onJoined: () -> Void
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var pairing: Pairing = .loading
    @State private var joined: CloudDevice?
    @State private var copied = false

    enum Pairing { case loading, ready(link: String, expires: Date?, qr: NSImage?), failed(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text(joined.map { "\($0.name) is connected" } ?? "Add iPhone")
                    .font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text(joined == nil ? "Open the Camera on your iPhone and point it at the code. Kore opens and joins this vault."
                                   : "It syncs this vault through Kore Cloud from now on, within seconds of every change.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if joined != nil {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(MacTokens.success.opacity(0.12))
                    KoreIcon(name: "CheckCircle", size: 64).foregroundStyle(MacTokens.success)
                }
                .aspectRatio(1, contentMode: .fit)
                HStack {
                    Spacer()
                    SettingsButton(title: "Done", kind: .primary) { dismiss() }
                }
            } else {
                code
                if case .ready(let link, let expires, _) = pairing {
                    HStack(spacing: MacTokens.space3) {
                        Text(expires.map { "Works once, until \($0.formatted(date: .omitted, time: .shortened))." } ?? "Works once, for 10 minutes.")
                            .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        Spacer()
                        SettingsButton(title: copied ? "Copied" : "Copy link", icon: copied ? "Check" : "Copy") { copy(link) }
                    }
                }
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 360)
        .task { await start() }
        .task(id: joined == nil) { await watchForJoin() }
    }

    /// Dark modules on a light tile in both themes, the way cameras read best:
    /// the theme's surface and ink, swapped in dark.
    private var code: some View {
        let tile = scheme == .dark ? MacTokens.text : MacTokens.surface
        let ink = scheme == .dark ? MacTokens.surface : MacTokens.text
        return ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tile)
            switch pairing {
            case .loading:
                ProgressView().controlSize(.small)
            case .ready(_, _, let qr):
                if let qr {
                    Image(nsImage: qr).renderingMode(.template).interpolation(.none).resizable().aspectRatio(1, contentMode: .fit)
                        .foregroundStyle(ink).padding(MacTokens.space5)
                        .accessibilityLabel("QR code to add an iPhone")
                }
            case .failed(let why):
                Text(why).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(ink)
                    .multilineTextAlignment(.center).padding(MacTokens.space5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func start() async {
        do {
            let made = try await KoreAppCloud.pairing(owner)
            pairing = .ready(link: made.link, expires: made.expires, qr: Self.qr(made.link))
        } catch {
            pairing = .failed((error as? LocalizedError)?.errorDescription ?? "Kore Cloud did not answer. Try again in a moment.")
        }
    }

    /// Tauri asks for the list again every few seconds while the code shows.
    private func watchForJoin() async {
        while joined == nil, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if let devices = try? await cloud.devices(), let new = devices.devices.first(where: { !known.contains($0.id) }) {
                withAnimation(MacTokens.smooth) { joined = new }
                onJoined()
            }
        }
    }

    private func copy(_ link: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    /// The link as a QR code, one pixel per module (drawn without smoothing),
    /// its modules opaque and the rest clear, so a tint draws it.
    static func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let invert = CIFilter.colorInvert()
        invert.inputImage = filter.outputImage
        let mask = CIFilter.maskToAlpha()
        mask.inputImage = invert.outputImage
        guard let output = mask.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        let made = NSImage(cgImage: image, size: NSSize(width: output.extent.width, height: output.extent.height))
        made.isTemplate = true
        return made
    }
}
