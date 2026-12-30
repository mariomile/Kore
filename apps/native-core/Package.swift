// swift-tools-version:6.0
import PackageDescription

// KoreCore: what Kore Native for iPhone and for Mac share below their screens,
// built on Linux. See README.md for what may live here.

/// Files that only an Apple system can run. They leave this list as their
/// Apple half moves out of the shared folders.
let appleOnly = [
    "Chat/AppleEngine.swift",
    "Chat/AttachmentReading.swift",
    "Chat/ChatGPTSignInPage.swift",
    "Chat/ChatPicking.swift",
    "Chat/Dictation.swift",
    "Chat/Keychain.swift",
    "Chat/OnDeviceSpeech.swift",
    "Chat/TauriKeychain.swift",
    "EditorCore/HiddenMarker.swift",
    "EditorCore/LastWordEnd.swift",
    "EditorCore/TableCells.swift",
    "EditorCore/TableGrid.swift",
    "EditorCore/TableStage.swift",
    "LivePages/LivePageBars.swift",
    "LivePages/LivePageCard.swift",
    "LivePages/LivePageHost.swift",
    "LivePages/LivePageSeat.swift",
    "LivePages/LivePageSnapshot.swift",
    "LivePages/LivePageStore.swift",
    "LivePages/LivePageTrial.swift",
    "Search/SemanticIndex.swift",
    "Sync/GitHubVault.swift",
    "Vault/CardFile.swift",
    "Vault/CardItem+Reading.swift",
    "Vault/CardPictures.swift",
    "Vault/CardPreviews.swift",
    "Vault/NameOnDisk.swift",
    "Vault/Perf.swift",
    "Vault/ProcessStart.swift",
    "Vault/ShareWake.swift",
    "Vault/SharedItems.swift",
    "Vault/TaskReminders.swift",
    "Vault/VaultChangeSignal.swift",
    "Vault/WebPagePicture.swift",
]

let slashRegex = SwiftSetting.enableUpcomingFeature("BareSlashRegexLiterals")

let package = Package(
    name: "KoreCore",
    dependencies: [.package(url: "https://github.com/apple/swift-crypto.git", from: "4.0.0")],
    targets: [
        .target(
            name: "KoreCore",
            dependencies: ["Accelerate", "CryptoKit", "Network", "libxml2", "os", "SQLite3"],
            exclude: appleOnly,
            swiftSettings: [slashRegex]
        ),
        // The apps' own test files, which import the app: here that name is the core.
        .testTarget(
            name: "KoreCoreTests",
            dependencies: ["KoreCore"],
            path: "Tests",
            resources: [.copy("CHANGELOG.md"), .copy("Fixtures")],
            swiftSettings: [slashRegex, .unsafeFlags(["-module-alias", "Kore_Native=KoreCore"])]
        ),
        // The system modules Linux lacks: Apple's names, over what Linux has.
        .target(name: "Accelerate", path: "Linux/Accelerate"),
        .target(name: "CryptoKit", dependencies: [.product(name: "Crypto", package: "swift-crypto")], path: "Linux/CryptoKit"),
        .target(name: "Network", path: "Linux/Network"),
        .target(name: "os", path: "Linux/os"),
        .systemLibrary(name: "libxml2", path: "Linux/libxml2", pkgConfig: "libxml-2.0", providers: [.apt(["libxml2-dev"])]),
        .systemLibrary(name: "SQLite3", path: "Linux/SQLite3", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
    ],
    swiftLanguageModes: [.v5]
)
