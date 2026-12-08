#if DEBUG
import AppKit
import SidebarCore
import SwiftUI

/// Development builds only: draws every welcome page and state offscreen to PNGs (made-up profiles and Spaces),
/// for design review, then quits:
///   SIDEBAR_DATA_DIR=<empty temp dir> SIDEBAR_IMPORT_DIR=<made-up Arc folder> SIDEBAR_ONBOARDING_SHOTS=<out dir> SidekickSidebar
@MainActor enum OnboardingShots {
  static func render(to dir: String) throws {
    let out = URL(filePath: dir)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let size = NSSize(width: OnboardingView.size.width, height: OnboardingView.size.height)
    let arc = try DemoData.layout()
    let three = [profile("Default", "Alex", 0x3D6FD9), profile("Profile 1", "Work", 0xD9643D), profile("Profile 3", "Side project", 0x3DA86F)]
    let six = three + [profile("Profile 4", "School", 0x9C5BD6), profile("Profile 5", "Family", 0xD9A23D), profile("Profile 7", "Testing", nil)]

    func model(_ page: OnboardingPage, chrome: [ChromeProfiles.Info] = three, hasArc: Bool = true, _ change: (OnboardingModel) -> Void = { _ in }) -> OnboardingModel {
      let m = OnboardingModel(flow: Onboarding(mac: .init(hasChrome: !chrome.isEmpty, hasArc: hasArc), page: page), hasChrome: !chrome.isEmpty,
                              chromeProfiles: chrome, plan: hasArc ? ArcImportPlan(arc: arc, existing: SidebarState.empty().layout, targets: chrome.prefix(2).map(\.folder)) : nil)
      change(m)
      return m
    }
    var n = 0
    func shot(_ name: String, _ m: OnboardingModel, t: Double = 2.5) {
      n += 1
      StoreScreenshots.save(OnboardingView(model: m).environment(\.demoTime, t), out.appending(path: String(format: "%02d-%@.png", n, name)), size: size)
    }

    shot("welcome", model(.welcome), t: 2.2)
    shot("browsers", model(.browsers))
    shot("browsers-no-chrome", model(.browsers, chrome: []))
    shot("chrome-coming-soon", model(.chrome))
    shot("chrome-not-live-but-installed", model(.chrome) { m in m.connected = ["Default"]; m.installed = ["Default", "Profile 1"] })
    shot("chrome-closed", model(.chrome) { m in m.installed = ["Default", "Profile 1"]; m.chromeRunning = false })
    shot("chrome-live-mixed", model(.chrome) { m in m.storeLive = true; m.connected = ["Default"]; m.requested = ["Profile 1"]; m.picked.remove("Profile 3") })
    shot("chrome-six-profiles", model(.chrome, chrome: six) { m in m.storeLive = true; m.connected = ["Default", "Profile 4"] })
    shot("arc-everything", model(.arc))
    shot("arc-choose", model(.arc) { m in m.arcChoice = .choose; if let id = m.plan?.choices.last?.id { m.plan?.set(id, include: false) } })
    shot("arc-fresh", model(.arc) { $0.arcChoice = .fresh })
    shot("arc-imported", model(.arc) { $0.imported = 3 })
    for (p, times) in [(OnboardingPage.tourSidebar, [1.3, 2.2, 5.0]), (.tourCommandBar, [2.2, 3.6]), (.tourPins, [2.0, 5.2]),
                       (.tourLibrary, [2.0, 6.0]), (.tourPause, [1.4, 3.2])] {
      for t in times { shot("\(p)-t\(t)", model(p), t: t) }
    }
    shot("preferences", model(.preferences))
    shot("done", model(.done) { m in m.connected = ["Default"]; m.imported = 3 })
    shot("done-no-chrome", model(.done, chrome: [], hasArc: false) { m in m.openAtLogin = false })
    StoreScreenshots.save(WhatsNewCard(tour: {}, done: {}), out.appending(path: "\(n + 1)-whats-new.png"),
                          size: NSSize(width: WhatsNewCard.size.width, height: WhatsNewCard.size.height))
  }

  private static func profile(_ folder: String, _ name: String, _ rgb: Int?) -> ChromeProfiles.Info {
    ChromeProfiles.Info(folder: folder, name: name, color: rgb.map {
      NSColor(srgbRed: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)
    })
  }
}
#endif
