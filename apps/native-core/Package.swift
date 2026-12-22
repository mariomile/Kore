// swift-tools-version:6.0
import PackageDescription

// KoreCore: what Kore Native for iPhone and for Mac share below their screens.
// See README.md for what may live here and how it is built.

/// Files that only an Apple system can run. They leave this list as their
/// Apple half moves out of the shared folders.
let appleOnly = [
    "Search/SemanticIndex.swift",
    "Vault/GitHubVault.swift",
    "Vault/Perf.swift",
    "Vault/SharedItems.swift",
    "Vault/TaskReminders.swift",
    "Vault/VaultChangeSignal.swift",
]

var core = Target.target(
    name: "KoreCore",
    exclude: appleOnly,
    swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
)

/// The apps' own test files, which import the app: here that name is the core.
let tests = Target.testTarget(
    name: "KoreCoreTests",
    dependencies: ["KoreCore"],
    path: "Tests",
    resources: [.copy("CHANGELOG.md"), .copy("Fixtures")],
    swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals"), .unsafeFlags(["-module-alias", "Kore_Native=KoreCore"])]
)

var packages: [Package.Dependency] = []
var standIns: [Target] = []

#if os(Linux)
// Linux has no CryptoKit, no `os` and no SQLite of its own: the same names, over what it has.
packages = [.package(url: "https://github.com/apple/swift-crypto.git", from: "4.0.0")]
standIns = [
    .target(name: "CryptoKit", dependencies: [.product(name: "Crypto", package: "swift-crypto")], path: "Linux/CryptoKit"),
    .target(name: "Network", path: "Linux/Network"),
    .target(name: "os", path: "Linux/os"),
    .systemLibrary(name: "libxml2", path: "Linux/libxml2", pkgConfig: "libxml-2.0", providers: [.apt(["libxml2-dev"])]),
    .systemLibrary(name: "SQLite3", path: "Linux/SQLite3", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
]
core.dependencies = ["CryptoKit", "Network", "libxml2", "os", "SQLite3"]
#endif

let package = Package(
    name: "KoreCore",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [.library(name: "KoreCore", targets: ["KoreCore"])],
    dependencies: packages,
    targets: [core, tests] + standIns,
    swiftLanguageModes: [.v5]
)
