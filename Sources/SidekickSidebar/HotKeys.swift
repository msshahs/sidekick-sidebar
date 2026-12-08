import Carbon.HIToolbox

/// System-wide shortcuts through macOS's hot-key service: no Accessibility or Input Monitoring
/// permission needed. The app turns them on only while one of its own tab windows (or the sidebar)
/// is in front, so Cmd+S, Cmd+D, Cmd+T keep their normal meaning everywhere else.
@MainActor
final class HotKeys {
  struct Key {
    let code: Int, modifiers: Int
    let action: @MainActor () -> Void
  }

  private var refs: [EventHotKeyRef] = []
  private var actions: [UInt32: @MainActor () -> Void] = [:]
  private var handler: EventHandlerRef?
  private var names: [UInt32: String] = [:]
  private(set) var active = false
  /// Told which shortcut was pressed (for the activity log).
  var onPress: ((String) -> Void)?

  /// Ids start after this, so two sets of shortcuts (e.g. the always-on Pause key) never answer for each other.
  private let base: UInt32

  init(idBase: UInt32 = 0) {
    base = idBase
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
      var id = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      let me = Unmanaged<HotKeys>.fromOpaque(userData!).takeUnretainedValue()
      return MainActor.assumeIsolated {
        guard let action = me.actions[id.id] else { return OSStatus(eventNotHandledErr) } // another set's key
        me.onPress?(me.names[id.id] ?? "?"); action()
        return noErr
      }
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
  }

  /// Registers `keys` (replacing any previous set).
  func enable(_ keys: [Key]) {
    disable()
    for (i, key) in keys.enumerated() {
      var ref: EventHotKeyRef?
      let id = EventHotKeyID(signature: OSType(0x5342_4152) /* 'SBAR' */, id: base + UInt32(i + 1))
      if RegisterEventHotKey(UInt32(key.code), UInt32(key.modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
        refs.append(ref)
        actions[id.id] = key.action
        names[id.id] = Self.label(key)
      }
    }
    active = true
  }

  func disable() {
    refs.forEach { UnregisterEventHotKey($0) }
    refs = []; actions = [:]; active = false
  }

  /// "⌃⌘T"-style name for the log.
  static func label(_ k: Key) -> String {
    let mods = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { k.modifiers & $0.0 != 0 }.map(\.1).joined()
    let letters = [kVK_ANSI_S: "S", kVK_ANSI_D: "D", kVK_ANSI_T: "T", kVK_ANSI_N: "N", kVK_ANSI_L: "L", kVK_ANSI_W: "W", kVK_ANSI_Equal: "=", kVK_ANSI_Minus: "-", kVK_ANSI_Z: "Z",
                   kVK_ANSI_K: "K", kVK_ANSI_C: "C", kVK_ANSI_J: "J", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
    return mods + (letters[k.code] ?? digits.firstIndex(of: k.code).map { String($0 + 1) } ?? "#\(k.code)")
  }

  static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
}
