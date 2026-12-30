import AppKit
import Darwin
import ObjectiveC

@MainActor
enum Conflicts {
    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY | RTLD_LOCAL) != nil,
              let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        return type.init()
    }()

    static func detected() -> [String] {
        var names: [String] = []
        if nightShiftActive() { names.append("Night Shift (active)") }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for (id, name) in [("org.herf.Flux", "f.lux"), ("app.phos.Home", "Phos"),
                           ("app.phos.Screen", "Phos Lite")] where running.contains(id) {
            names.append("\(name) (running)")
        }
        return names
    }

    private static func nightShiftActive() -> Bool {
        guard let client,
              let method = class_getInstanceMethod(type(of: client), NSSelectorFromString("getBlueLightStatus:")),
              method_getNumberOfArguments(method) == 3 else { return false }
        let result = method_copyReturnType(method)
        defer { free(result) }
        guard let argument = method_copyArgumentType(method, 2) else { return false }
        defer { free(argument) }
        // shortcut: only the verified 40-byte ABI is supported; update when CoreBrightness changes it.
        guard String(cString: result) == "B",
              String(cString: argument) == "^{?=BBBi{?={?=ii}{?=ii}}QB}" else { return false }
        typealias Read = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer) -> Bool
        let read = unsafeBitCast(method_getImplementation(method), to: Read.self)
        return withUnsafeTemporaryAllocation(of: UInt64.self, capacity: 5) { status in
            status.initialize(repeating: 0)
            let bytes = UnsafeMutableRawBufferPointer(status)
            return read(client, NSSelectorFromString("getBlueLightStatus:"), bytes.baseAddress!)
                && bytes[32] == 1 && bytes[0] == 1
        }
    }
}
