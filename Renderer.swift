import AppKit
import CoreGraphics

@MainActor
final class Renderer {
    private var windows: [CGDirectDisplayID: NSPanel] = [:]
    private var tables: [CGDirectDisplayID: TransferTable] = [:]
    private var current: [CGDirectDisplayID: Filter] = [:]
    private var timer: Timer?
    var didChangeContrastAvailability: ((Bool) -> Void)?
    private(set) var contrastUnavailable = false {
        didSet {
            if contrastUnavailable != oldValue { didChangeContrastAvailability?(!contrastUnavailable) }
        }
    }

    // Transform calibrated samples rather than reading back a table we already changed.
    nonisolated static func transfer(_ samples: [CGGammaValue], filter: Filter, multiplier: Double) -> [CGGammaValue] {
        guard samples.count > 1 else { return samples }
        let contrast = (filter.contrast - 0.5) * 1.7
        let brightness = 1 - filter.dimming * 0.8
        if contrast == 0 {
            let gain = Float(brightness * multiplier)
            return gain == 1 ? samples : samples.map { $0 * gain }
        }
        let last = samples.count - 1
        return samples.indices.map { index in
            let x = Double(index) / Double(last)
            let adjusted = max(0, min(1, x + contrast * x * (1 - x) * (2 * x - 1)))
            let position = adjusted * Double(last)
            let lower = Int(position)
            let upper = min(last, lower + 1)
            let fraction = Float(position - Double(lower))
            let calibrated = samples[lower] * (1 - fraction) + samples[upper] * fraction
            return calibrated * Float(brightness * multiplier)
        }
    }

    nonisolated static func interpolate(_ from: Filter, _ to: Filter, progress: Double) -> Filter {
        let t = max(0, min(1, progress))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return Filter(warmth: mix(from.warmth, to.warmth),
                      dimming: mix(from.dimming, to.dimming),
                      matte: mix(from.matte, to.matte),
                      grain: mix(from.grain, to.grain),
                      red: mix(from.red, to.red),
                      contrast: mix(from.contrast, to.contrast))
    }

    private static let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[Self.screenNumber] as? NSNumber)?.uint32Value
    }

    private func restore(_ id: CGDirectDisplayID) {
        guard let table = tables[id], CGDisplayIsOnline(id) != 0 else { return }
        if !table.matches(id) || table.restore(id) {
            tables[id] = nil
        } else {
            tables[id]?.curve = nil
        }
    }

    func clear() {
        timer?.invalidate()
        timer = nil
        for id in Array(tables.keys) { restore(id) }
        for window in windows.values { window.close() }
        windows.removeAll()
        current.removeAll()
        contrastUnavailable = false
    }

    func refresh() {
        timer?.invalidate()
        timer = nil
        // Reconnecting can assign the same physical display a different numeric ID.
        for id in NSScreen.screens.compactMap(displayID) where tables[id]?.matches(id) != true {
            if let oldID = tables.keys.first(where: { tables[$0]?.matches(id) == true }) {
                tables[id] = tables.removeValue(forKey: oldID)
            }
        }
        // Restore before recapturing, including after a display wakes with our table still installed.
        for id in Array(tables.keys) { restore(id) }
        current.removeAll()
    }

    func apply(_ filters: [CGDirectDisplayID: Filter], animated: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard animated, filters != current, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            render(filters)
            return
        }
        let start = current
        let ids = Set(start.keys).union(filters.keys)
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self = self else { timer.invalidate(); return }
                let progress = min(1, (ProcessInfo.processInfo.systemUptime - started) / 0.25)
                if progress >= 1 {
                    timer.invalidate()
                    self.timer = nil
                    self.render(filters)
                } else {
                    let eased = progress * progress * (3 - 2 * progress)
                    var frame: [CGDirectDisplayID: Filter] = [:]
                    frame.reserveCapacity(ids.count)
                    for id in ids {
                        frame[id] = Self.interpolate(start[id] ?? Filter(), filters[id] ?? Filter(), progress: eased)
                    }
                    self.render(frame)
                }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func render(_ filters: [CGDirectDisplayID: Filter]) {
        current.removeAll(keepingCapacity: true)
        var active = Set<CGDirectDisplayID>()
        var unavailable = false
        for screen in NSScreen.screens {
            guard let id = displayID(screen), let filter = filters[id] else { continue }
            current[id] = filter
            var overlay = filter
            let curve = TransferTable.Curve(filter)
            if curve == TransferTable.Curve(Filter()) {
                restore(id)
            } else if var table = tables[id] ?? TransferTable(id) {
                if table.curve == curve || table.set(id, filter: filter) {
                    table.curve = curve
                    tables[id] = table
                    overlay.warmth = 0
                    overlay.red = 0
                    overlay.dimming = 0
                    overlay.contrast = 0.5
                } else {
                    tables[id] = table
                    restore(id)
                }
            }
            if overlay.contrast != 0.5 {
                unavailable = true
                // Source-over can soften contrast, but cannot increase it.
                overlay.contrast = min(overlay.contrast, 0.5)
            }
            guard overlay != Filter() else { continue }
            active.insert(id)
            let window: NSPanel
            if let existing = windows[id] {
                window = existing
            } else {
                window = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                window.animationBehavior = .none
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.hidesOnDeactivate = false
                window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                window.contentView = FilterView(frame: NSRect(origin: .zero, size: screen.frame.size))
                windows[id] = window
            }
            (window.contentView as? FilterView)?.filter = overlay
            if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
            if !window.isVisible {
                window.displayIfNeeded()
                window.orderFrontRegardless()
            }
        }
        for id in windows.keys.filter({ !active.contains($0) }) {
            windows.removeValue(forKey: id)?.close()
        }
        for id in tables.keys.filter({ current[$0] == nil }) { restore(id) }
        contrastUnavailable = unavailable
    }
}

private struct TransferTable {
    struct Curve: Equatable {
        let warmth, dimming, red, contrast: Double
        init(_ filter: Filter) {
            warmth = filter.warmth
            dimming = filter.dimming
            red = filter.red
            contrast = filter.contrast
        }
    }

    var curve: Curve?
    private let uuid: CFUUID
    private let r, g, b: [CGGammaValue]

    init?(_ id: CGDirectDisplayID) {
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 1,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        var r = [CGGammaValue](repeating: 0, count: Int(capacity))
        var g = r, b = r, count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &r, &g, &b, &count) == .success,
              count > 1, count <= capacity, r[Int(count) - 1] > 0,
              g[Int(count) - 1] > 0, b[Int(count) - 1] > 0 else { return nil }
        self.uuid = uuid
        if count < capacity {
            r.removeLast(Int(capacity - count))
            g.removeLast(Int(capacity - count))
            b.removeLast(Int(capacity - count))
        }
        self.r = r
        self.g = g
        self.b = b
    }

    func matches(_ id: CGDirectDisplayID) -> Bool {
        guard let display = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
        return CFEqual(uuid, display)
    }

    func restore(_ id: CGDirectDisplayID) -> Bool {
        CGSetDisplayTransferByTable(id, UInt32(r.count), r, g, b) == .success
    }

    @MainActor
    func set(_ id: CGDirectDisplayID, filter: Filter) -> Bool {
        let green = (1 - filter.warmth * 0.32) * (1 - filter.red * 0.70)
        let blue = (1 - filter.warmth * 0.78) * (1 - filter.red * 0.83)
        return CGSetDisplayTransferByTable(id, UInt32(r.count),
            Renderer.transfer(r, filter: filter, multiplier: 1),
            Renderer.transfer(g, filter: filter, multiplier: green),
            Renderer.transfer(b, filter: filter, multiplier: blue)) == .success
    }
}

@MainActor
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class FilterView: NSView {
    var filter: Filter? {
        didSet { if filter != oldValue { needsDisplay = true } }
    }

    private static let grainImage: NSImage = {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var state: UInt32 = 0x7f4a7c15
        for index in 0..<(side * side) {
            state = state &* 1664525 &+ 1013904223
            let alpha: UInt8 = 32
            let value: UInt8 = state & 0x80000000 == 0 ? 0 : alpha
            pixels[index * 4] = value
            pixels[index * 4 + 1] = value
            pixels[index * 4 + 2] = value
            pixels[index * 4 + 3] = alpha
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return NSImage(cgImage: image, size: NSSize(width: side, height: side))
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard let filter = filter, let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        func fill(_ color: NSColor) {
            color.setFill()
            dirtyRect.fill(using: .sourceOver)
        }
        if filter.contrast < 0.5 {
            fill(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: (0.5 - filter.contrast) * 0.425))
        }
        if filter.matte > 0 {
            fill(NSColor(srgbRed: 0.7, green: 0.7, blue: 0.7, alpha: min(1, filter.matte) * 0.25))
        }
        if filter.warmth > 0 {
            fill(NSColor(srgbRed: 1, green: 0.55, blue: 0.02, alpha: min(1, filter.warmth) * 0.23))
        }
        if filter.red > 0 {
            fill(NSColor(srgbRed: 0.86, green: 0, blue: 0, alpha: min(1, filter.red) * 0.26))
        }
        if filter.grain > 0 {
            context.saveGState()
            context.setAlpha(min(1, filter.grain))
            fill(NSColor(patternImage: Self.grainImage))
            context.restoreGState()
        }
        if filter.dimming > 0 {
            fill(NSColor(srgbRed: 0, green: 0, blue: 0, alpha: min(1, filter.dimming) * 0.8))
        }
    }
}
