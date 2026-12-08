// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "SidekickSidebar",
  platforms: [.macOS(.v15)],
  dependencies: [
    // Automatic updates (MIT): the standard updater for Mac apps outside the App Store.
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
  ],
  targets: [
    // Data model, Arc import and sidebar state. No UI, so it is fully unit-tested.
    .target(name: "SidebarCore"),
    // The sidebar app itself (SwiftUI + AppKit).
    .executableTarget(
      name: "SidekickSidebar", dependencies: ["SidebarCore", .product(name: "Sparkle", package: "Sparkle")],
      // Sparkle.framework is embedded in Contents/Frameworks of the app bundle (scripts/make-app.sh).
      linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
    // Helper Chrome launches for the extension; only relays bytes to the running app.
    .executableTarget(name: "sidebar-host"),
    .testTarget(name: "SidebarCoreTests", dependencies: ["SidebarCore"], resources: [.copy("Fixtures")]),
  ]
)
