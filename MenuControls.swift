import AppKit
import Carbon.HIToolbox

@MainActor
final class MenuControls: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let togglePanel: () -> Void
    private let toggleFilter: () -> Void
    private let preview: (Bool) -> Void
    private let adjustIntensity: (Double) -> Void
    private var handler: EventHandlerRef?
    private var toggleKey: EventHotKeyRef?
    private var previewKey: EventHotKeyRef?
    private let favorite: (Int) -> Void
    private var favoriteKeys: [Int: EventHotKeyRef] = [:]
    private static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    private var scrollMonitor: Any?
    private var toggleDown = false
    private var previewDown = false

    var button: NSStatusBarButton? { item.button }
    var shortcutAvailable: Bool { toggleKey != nil }
    var previewAvailable: Bool { previewKey != nil }

    init(togglePanel: @escaping () -> Void, toggleFilter: @escaping () -> Void,
         preview: @escaping (Bool) -> Void, adjustIntensity: @escaping (Double) -> Void,
         favorite: @escaping (Int) -> Void) {
        self.favorite = favorite
        self.togglePanel = togglePanel
        self.toggleFilter = toggleFilter
        self.preview = preview
        self.adjustIntensity = adjustIntensity
        super.init()

        button?.target = self
        button?.action = #selector(clicked)
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        update(enabled: false, mode: "", intensity: 0, previewing: false)
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let button = self.button, event.window === button.window,
                  button.bounds.contains(button.convert(event.locationInWindow, from: nil)) else { return event }
            let delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.002 : 0.05)
            if delta != 0 { self.adjustIntensity(min(1, max(-1, delta))) }
            return nil
        }

        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &hotKey) == noErr,
                  hotKey.signature == 0x5041504C, (1...5).contains(hotKey.id) else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated {
                Unmanaged<MenuControls>.fromOpaque(context).takeUnretainedValue()
                    .handleKey(hotKey.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result == noErr {
            let modifiers = Self.modifiers
            RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, EventHotKeyID(signature: 0x5041504C, id: 1),
                                GetApplicationEventTarget(), 0, &toggleKey)
            RegisterEventHotKey(UInt32(kVK_ANSI_O), modifiers, EventHotKeyID(signature: 0x5041504C, id: 2),
                                GetApplicationEventTarget(), 0, &previewKey)
        }
    }

    func registerFavorites(_ slots: Set<Int>) -> Set<Int> {
        for slot in favoriteKeys.keys.filter({ !slots.contains($0) }) {
            if let ref = favoriteKeys.removeValue(forKey: slot) { UnregisterEventHotKey(ref) }
        }
        let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3]
        for slot in slots where (1...3).contains(slot) && favoriteKeys[slot] == nil && handler != nil {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5041504C, id: UInt32(slot + 2))
            if RegisterEventHotKey(UInt32(codes[slot - 1]), Self.modifiers, id, GetApplicationEventTarget(), 0, &key) == noErr {
                favoriteKeys[slot] = key
            }
        }
        return slots.subtracting(favoriteKeys.keys)
    }

    func update(enabled: Bool, mode: String, intensity: Double, previewing: Bool) {
        guard let button else { return }
        button.image = enabled && !previewing ? Self.onIcon : Self.offIcon
        let state = previewing ? "previewing original" : (enabled ? "on" : "off")
        let detail = mode.isEmpty ? "" : " — \(mode) (\(Int((intensity * 100).rounded()))%)"
        button.toolTip = "Papel: \(state)\(detail)"
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { toggleFilter() }
        else { togglePanel() }
    }

    private func handleKey(_ id: UInt32, pressed: Bool) {
        if id == 1 {
            guard pressed != toggleDown else { return }
            toggleDown = pressed
            if pressed { toggleFilter() }
        } else if id == 2 {
            guard pressed != previewDown else { return }
            previewDown = pressed
            preview(pressed)
        } else if pressed {
            favorite(Int(id) - 2)
        }
    }

    private static let onIcon = paperIcon(enabled: true)
    private static let offIcon = paperIcon(enabled: false)

    private static func paperIcon(enabled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let outline = NSBezierPath()
            outline.move(to: NSPoint(x: 4.5, y: 1.5))
            outline.line(to: NSPoint(x: 13.5, y: 1.5))
            outline.line(to: NSPoint(x: 13.5, y: 12.5))
            outline.line(to: NSPoint(x: 9.5, y: 16.5))
            outline.line(to: NSPoint(x: 4.5, y: 16.5))
            outline.close()
            NSColor.black.setStroke()
            outline.lineWidth = 1
            outline.lineJoinStyle = .round
            outline.stroke()
            let fold = NSBezierPath()
            fold.move(to: NSPoint(x: 9.5, y: 16))
            fold.line(to: NSPoint(x: 9.5, y: 12.5))
            fold.line(to: NSPoint(x: 13, y: 12.5))
            fold.lineWidth = 1
            fold.stroke()
            if enabled {
                let mark = NSBezierPath()
                mark.move(to: NSPoint(x: 6.5, y: 7))
                mark.line(to: NSPoint(x: 8, y: 5.5))
                mark.line(to: NSPoint(x: 11.5, y: 9))
                mark.lineWidth = 1.4
                mark.lineCapStyle = .round
                mark.lineJoinStyle = .round
                mark.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    deinit {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        if let toggleKey { UnregisterEventHotKey(toggleKey) }
        if let previewKey { UnregisterEventHotKey(previewKey) }
        for key in favoriteKeys.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        MainActor.assumeIsolated {
            if previewDown { preview(false) }
            NSStatusBar.system.removeStatusItem(item)
        }
    }
}
