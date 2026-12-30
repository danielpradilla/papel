import Foundation

// macOS Accessibility > Display > Color Filters. Resolve every private API before writing.
final class Saturation {
    private struct State: Equatable, Codable {
        let enabled: Bool
        let type: Int32
        let intensity: Double
    }

    private let enabled: @convention(c) (Int32) -> Bool
    private let setEnabled: @convention(c) (Int32, Bool) -> Void
    private let type: @convention(c) (Int32) -> Int32
    private let setType: @convention(c) (Int32, Int32) -> Void
    private let intensity: @convention(c) (Int32) -> Double
    private let setIntensity: @convention(c) (Int32, Double) -> Void
    private let refresh: @convention(c) (Int32) -> Void
    private struct Backup: Codable {
        let owner: Int32
        let state: State
    }

    private static let journal = URL.applicationSupportDirectory
        .appending(path: "info.danielpradilla.Papel/ColorFilter.json")
    private var original: State?
    private var watchdog: Process?
    private var pipe: Pipe?

    init?() {
        guard let ma = dlopen("/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility", RTLD_NOW),
              let ua = dlopen("/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess", RTLD_NOW),
              let getOn = dlsym(ma, "MADisplayFilterPrefGetCategoryEnabled"),
              let putOn = dlsym(ma, "MADisplayFilterPrefSetCategoryEnabled"),
              let getType = dlsym(ma, "MADisplayFilterPrefGetType"),
              let putType = dlsym(ma, "MADisplayFilterPrefSetType"),
              let getLevel = dlsym(ma, "MADisplayFilterPrefGetGrayscaleCorrectionIntensity"),
              let putLevel = dlsym(ma, "MADisplayFilterPrefSetGrayscaleCorrectionIntensity"),
              let start = dlsym(ua, "_UniversalAccessDStart") else { return nil }
        enabled = unsafeBitCast(getOn, to: (@convention(c) (Int32) -> Bool).self)
        setEnabled = unsafeBitCast(putOn, to: (@convention(c) (Int32, Bool) -> Void).self)
        type = unsafeBitCast(getType, to: (@convention(c) (Int32) -> Int32).self)
        setType = unsafeBitCast(putType, to: (@convention(c) (Int32, Int32) -> Void).self)
        intensity = unsafeBitCast(getLevel, to: (@convention(c) (Int32) -> Double).self)
        setIntensity = unsafeBitCast(putLevel, to: (@convention(c) (Int32, Double) -> Void).self)
        refresh = unsafeBitCast(start, to: (@convention(c) (Int32) -> Void).self)
    }

    private var current: State {
        State(enabled: enabled(1), type: type(1), intensity: intensity(1))
    }

    private func apply(_ state: State) {
        let previous = current
        if previous.intensity != state.intensity { setIntensity(1, state.intensity) }
        if previous.type != state.type { setType(1, state.type) }
        if previous.enabled != state.enabled { setEnabled(1, state.enabled) }
        refresh(8)
    }

    // The Accessibility preference outlives the process. A blocked reader wakes on
    // EOF even after a crash. The journal also covers a reboot or both processes dying.
    static func watch(owner: Int32) {
        _ = FileHandle.standardInput.readDataToEndOfFile()
        _ = Saturation()?.recover(owner: owner)
    }

    private func startWatchdog() throws {
        if watchdog?.isRunning == true { return }
        let child = Process()
        let input = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--restore-on-exit", String(getpid())]
        child.standardInput = input
        try child.run()
        pipe = input
        watchdog = child
    }

    private func save(_ state: State) throws {
        let url = Self.journal
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Backup(owner: getpid(), state: state))
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        try data.write(to: url, options: .atomic)
    }

    func recover(owner: Int32? = nil) -> Bool {
        let url = Self.journal
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            guard flock(file.fileDescriptor, LOCK_EX) == 0 else { return false }
            guard FileManager.default.fileExists(atPath: url.path) else { return true }
            let backup = try JSONDecoder().decode(Backup.self, from: Data(contentsOf: url))
            if let owner {
                guard backup.owner == owner else { return true }
            } else if kill(backup.owner, 0) == 0 { return false }
            apply(backup.state)
            guard current == backup.state else { return false }
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return !FileManager.default.fileExists(atPath: url.path)
        }
    }

    func setDesaturation(_ amount: Double) -> Bool {
        guard amount > 0 else {
            guard let original else { return true }
            apply(original)
            guard current == original else { return false }
            do { try FileManager.default.removeItem(at: Self.journal) }
            catch { return false }
            self.original = nil
            return true
        }
        let target = State(enabled: true, type: 1, intensity: min(1, max(0.1, amount)))
        if original == nil {
            let previous = current
            if previous == target { return true }
            do {
                try startWatchdog()
                try save(previous)
            } catch { return false }
            original = previous
        }
        if current != target { apply(target) }
        let actual = current
        return actual.enabled && actual.type == 1 && abs(actual.intensity - target.intensity) < 0.001
    }

    func shutdown() {
        _ = setDesaturation(0)
        try? pipe?.fileHandleForWriting.close()
        pipe = nil
    }
}

