import SwiftUI
import ServiceManagement

private extension Mode {
    var swatch: Color {
        switch self {
        case .paper: Color(red: 0.94, green: 0.88, blue: 0.75)
        case .color: .white
        case .grayscale: Color(white: 0.65)
        case .sunset: Color(red: 1, green: 0.73, blue: 0.49)
        case .amber: Color(red: 0.96, green: 0.55, blue: 0.12)
        case .ember: Color(red: 0.84, green: 0.28, blue: 0.12)
        case .red: Color(red: 0.64, green: 0.08, blue: 0.06)
        }
    }
}

struct Panel: View {
    @ObservedObject var model: Controller
    private enum Page: String { case main = "Papel", schedule = "Daily schedule", preferences = "Settings" }
    @State private var page = Page.main
    private var settings: Settings { model.settings }
    private var filter: Filter { settings.filter(for: model.target) }
    private var hasOverrides: Bool {
        settings.adjustments.contains { !$0.key.isEmpty && $0.value[settings.mode.rawValue] != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if page != .main {
                    Button { page = .main } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Back to Papel")
                }
                Text(page.rawValue).font(.system(size: 22, weight: .medium, design: .serif))
                Spacer()
                if page == .main {
                    Text(model.previewing ? "Original" : settings.enabled ? settings.mode.rawValue : "\(settings.mode.rawValue) · Off")
                        .foregroundStyle(.secondary).font(.callout)
                    Toggle("Papel", isOn: Binding(get: { settings.enabled }, set: { _ in model.toggle() }))
                        .labelsHidden().toggleStyle(.switch).help("Toggle all effects (⌃⌥⌘P)")
                }
            }
            switch page {
            case .main: controls
            case .schedule: ScheduleEditor(model: model)
            case .preferences: preferences
            }
        }
        .padding(16).frame(width: 360)
        .onDisappear { page = .main }
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) { ForEach(Mode.allCases.prefix(3), id: \.self) { preset($0) } }
            HStack(spacing: 6) { ForEach(Mode.allCases.dropFirst(3), id: \.self) { preset($0) } }
        }
        Divider()
        if model.displays.count > 1 || hasOverrides || !model.target.isEmpty {
            Picker("Adjust", selection: $model.target) {
                Text("Display defaults").tag("")
                ForEach(model.displays) { display in Text(display.name).tag(display.id) }
            }
            if model.target.isEmpty && hasOverrides {
                note("Displays with individual adjustments keep them.")
            }
        }
        VStack(spacing: 6) {
            slider("Warmth", \.warmth).help("Adjust color temperature without changing the brightness setting.")
            slider("Brightness", \.brightness).help("Adjust screen brightness in software, not the backlight.")
            slider("Contrast", \.contrast).help("50% preserves the original contrast.")
            level("Saturation", $model.settings.saturation).disabled(!model.saturationAvailable)
                .help("0% is grayscale. macOS supports 0–90% or full color on all displays.")
            slider("Red tint", \.red)
            Divider().padding(.vertical, 3)
            slider("Matte", \.matte)
            slider("Paper grain", \.grain)
            Divider().padding(.vertical, 3)
            level("Intensity", $model.settings.intensity).help("Scale all effects on every display.")
            if model.displays.count > 1 { note("Saturation and intensity affect all displays.") }
        }
        HStack {
            if !settings.enabled {
                note("Turn on Papel to see changes.")
            } else if settings.intensity < 1 {
                Button("Full intensity") { model.settings.intensity = 1 }
            }
            Spacer()
            Button(model.target.isEmpty ? "Reset \(settings.mode.rawValue)" : "Use display defaults") {
                model.settings.setFilter(nil, for: model.target)
            }
        }.controlSize(.small)
        if model.colorError { note("Couldn’t apply the color filter. Check Accessibility → Display → Color Filters.") }
        if model.contrastUnavailable { note("A display doesn’t support full contrast control.") }
        if !model.conflicts.isEmpty && settings.enabled {
            note("May affect colors: " + model.conflicts.joined(separator: ", "))
        }
        Divider()
        HStack {
            Toggle("Daily schedule", isOn: scheduleBinding)
            Spacer()
            Button("Edit schedule…") { page = .schedule }.controlSize(.small)
        }
        if let plan = model.schedule {
            if !settings.enabled { note("Paused until you turn Papel on.") }
            else { note("Next: \(plan.next.rawValue) at \(plan.date.formatted(date: .omitted, time: .shortened))") }
        }
        Divider()
        HStack {
            Button("Settings…") { page = .preferences }.keyboardShortcut(",")
            Spacer()
            Button("Quit Papel") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }
    }

    private var scheduleBinding: Binding<Bool> {
        Binding(get: { settings.scheduled }, set: { enabled in model.editSchedule { $0.scheduled = enabled } })
    }

    @ViewBuilder private var preferences: some View {
        Divider()
        Toggle("Open at login", isOn: Binding(get: { model.login == .enabled || model.login == .requiresApproval }, set: model.setLogin))
        if model.login == .requiresApproval {
            Button("Allow Papel in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error = model.loginError { note(error) }
        Divider()
        Text("Menu bar").font(.headline)
        Text("Right-click to turn Papel on or off. Scroll over the icon to change intensity.").fixedSize(horizontal: false, vertical: true)
        Divider()
        Text("Keyboard shortcuts").font(.headline)
        LabeledContent("Toggle Papel", value: model.menu?.shortcutAvailable == true ? "⌃⌥⌘P" : "Unavailable")
        LabeledContent("Hold for original colors", value: model.menu?.previewAvailable == true ? "⌃⌥⌘O" : "Unavailable")
        ForEach(1...3, id: \.self) { slot in
            HStack {
                Text("⌃⌥⌘\(slot)").monospacedDigit()
                if model.unavailableFavorites.contains(slot) { Text("In use").foregroundStyle(.secondary) }
                Picker("Shortcut \(slot)", selection: $model.settings.favorites[slot]) {
                    Text("Unassigned").tag(Mode?.none)
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden()
            }
        }
        Divider()
        Text("Other display filters").font(.headline)
        note(model.conflicts.isEmpty ? "No conflicts detected." : model.conflicts.joined(separator: ", ") + ". Turn off other filters if colors look wrong.")
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func preset(_ mode: Mode) -> some View {
        let selected = settings.mode == mode
        return Button { model.select(mode) } label: {
            VStack(spacing: 4) {
                Rectangle().fill(mode.swatch).frame(height: 26)
                    .overlay(Rectangle().strokeBorder(.black.opacity(0.16)))
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.body.bold())
                                .foregroundStyle(mode == .ember || mode == .red ? Color.white : .black)
                        }
                    }
                Text(mode.rawValue).font(.system(size: 12, weight: selected ? .semibold : .regular))
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(mode.rawValue)
            .accessibilityAddTraits(selected ? .isSelected : []).help("Turn on \(mode.rawValue)")
    }

    private func slider(_ label: String, _ path: WritableKeyPath<Filter, Double>) -> some View {
        level(label, Binding(get: { filter[keyPath: path] }, set: { newValue in
            var updated = filter
            updated[keyPath: path] = newValue
            model.settings.setFilter(updated, for: model.target)
        }))
    }

    private func level(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 80, alignment: .leading)
            Slider(value: value, in: 0...1).accessibilityLabel(label)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}
