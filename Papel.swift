import SwiftUI
import Combine
import ServiceManagement

@main
@MainActor
final class Papel: NSObject, NSApplicationDelegate {
    private let panel = NSPopover()
    private let model = Controller()
    private var observation: AnyCancellable?
    private lazy var menu = MenuControls(
        togglePanel: { [weak self] in self?.togglePanel() },
        toggleFilter: { [weak model] in model?.toggle() },
        preview: { [weak model] in model?.previewing = $0 },
        adjustIntensity: { [weak model] in model?.adjustIntensity($0) },
        favorite: { [weak model] in
            guard let model, let mode = model.settings.favorites[$0] else { return }
            model.select(mode)
        })

    static func main() {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--restore-on-exit", let owner = Int32(args[2]) {
            Saturation.watch(owner: owner)
            return
        }
        let app = NSApplication.shared
        let delegate = Papel()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.menu = menu
        model.bindFavorites()
        observation = model.$settings.combineLatest(model.$previewing).sink { [weak self] settings, preview in
            self?.menu.update(enabled: settings.enabled, mode: settings.mode.rawValue,
                              intensity: settings.intensity, previewing: preview)
        }
        panel.behavior = .transient
        let host = NSHostingController(rootView: Panel(model: model))
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        panel.contentViewController = host
        panel.contentSize = host.view.fittingSize
        if NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem {
            DispatchQueue.main.async { self.showPanel() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.shutdown() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    private func togglePanel() {
        if panel.isShown { panel.performClose(nil) } else { showPanel() }
    }

    private func showPanel() {
        guard let button = menu.button else { return }
        model.checkConflicts()
        model.login = SMAppService.mainApp.status
        NSApp.unhide(nil)
        NSApp.activate()
        if !panel.isShown { panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        panel.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
    }
}

struct Display: Identifiable {
    let number: CGDirectDisplayID
    let id: String
    let name: String

    init?(_ screen: NSScreen) {
        guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        number = n.uint32Value
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            id = CFUUIDCreateString(nil, uuid) as String
        } else { id = String(number) }
        name = screen.localizedName
    }
}

@MainActor
final class Controller: NSObject, ObservableObject {
    @Published var settings: Settings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings") }
            if oldValue.favorites != settings.favorites { bindFavorites() }
            render(animated: oldValue.enabled && settings.mode != oldValue.mode)
        }
    }
    @Published var displays: [Display] = []
    @Published var target = ""
    @Published var login = SMAppService.mainApp.status
    @Published var loginError: String?
    @Published var colorError = false
    @Published var contrastUnavailable = false
    @Published var previewing = false { didSet { if previewing != oldValue { render() } } }
    @Published var schedule: Schedule?
    @Published var conflicts: [String] = []
    @Published var unavailableFavorites: Set<Int> = []
    weak var menu: MenuControls?
    private let saturation = Saturation()
    private let renderer = Renderer()
    private var timer: Timer?
    private var colorTransition: Task<Void, Never>?
    private var lastDesaturation = 0.0
    private var stopped = false
    var saturationAvailable: Bool { saturation != nil }

    override init() {
        settings = UserDefaults.standard.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        super.init()
        if saturation?.recover() == false { colorError = true }
        renderer.didChangeContrastAvailability = { [weak self] available in self?.contrastUnavailable = !available }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refreshScreens), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSNotification.Name.NSSystemClockDidChange, NSNotification.Name.NSSystemTimeZoneDidChange, NSNotification.Name.NSCalendarDayChanged] {
            center.addObserver(self, selector: #selector(reschedule), name: name, object: nil)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(checkConflicts), name: name, object: nil)
        }
        reschedule()
        refreshScreens()
    }

    func bindFavorites() {
        unavailableFavorites = menu?.registerFavorites(Set(settings.favorites.keys)) ?? []
    }

    func select(_ mode: Mode) {
        var next = settings
        next.mode = mode
        next.enabled = true
        if next.intensity == 0 { next.intensity = 1 }
        settings = next
    }

    func toggle() {
        if settings.enabled { settings.enabled = false } else { select(settings.mode) }
    }

    func adjustIntensity(_ delta: Double) {
        let value = min(1, max(0, settings.intensity + delta))
        if value != settings.intensity { settings.intensity = value }
    }

    @objc func checkConflicts() {
        let names = Conflicts.detected()
        if names != conflicts { conflicts = names }
    }

    @objc private func wake() {
        previewing = false
        checkConflicts()
        reschedule()
        refreshScreens()
    }

    @objc private func refreshScreens() {
        renderer.refresh()
        displays = NSScreen.screens.compactMap(Display.init)
        if !displays.contains(where: { $0.id == target }) { target = "" }
        render()
    }

    func editSchedule(_ update: (inout Settings) -> Void) {
        var next = settings
        update(&next)
        if next.scheduled && !settings.scheduled { next.enabled = true }
        schedule = next.resolve(at: Date())
        if let schedule { next.mode = schedule.current }
        settings = next
        armTimer()
    }

    @objc private func reschedule() {
        schedule = settings.resolve(at: Date())
        if let schedule, settings.mode != schedule.current { settings.mode = schedule.current }
        armTimer()
    }

    private func armTimer() {
        timer?.invalidate()
        guard let schedule else { return }
        let alarm = Timer(fireAt: schedule.date, interval: 0, target: self, selector: #selector(reschedule), userInfo: nil, repeats: false)
        RunLoop.main.add(alarm, forMode: .common)
        timer = alarm
    }

    private func render(animated: Bool = false) {
        guard !stopped else { return }
        let active = settings.enabled && !previewing && settings.intensity > 0
        let amount = active ? settings.desaturation : 0
        colorTransition?.cancel()
        if animated && active && lastDesaturation != amount && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let from = lastDesaturation
            colorTransition = Task { [weak self] in
                for frame in 1...6 {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                    guard !Task.isCancelled else { return }
                    let t = Double(frame) / 6
                    self?.applyColor(frame == 6 ? amount : from + (amount - from) * t * t * (3 - 2 * t))
                }
            }
        } else {
            applyColor(amount)
        }
        guard active else { renderer.clear(); return }
        var filters: [CGDirectDisplayID: Filter] = [:]
        for display in displays { filters[display.number] = settings.filter(for: display.id).scaled(by: settings.intensity) }
        renderer.apply(filters, animated: animated)
    }

    private func applyColor(_ amount: Double) {
        let failed = !(saturation?.setDesaturation(amount) ?? (amount == 0))
        if !failed { lastDesaturation = amount }
        if colorError != failed { colorError = failed }
    }

    func shutdown() {
        stopped = true
        colorTransition?.cancel()
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        renderer.clear()
        saturation?.shutdown()
    }

    func setLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status
    }
}
