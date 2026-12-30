import SwiftUI
import CoreLocation

struct ScheduleEditor: View {
    @ObservedObject var model: Controller
    @StateObject private var location = LocationRequest()
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var manual = false
    @State private var added: UUID?
    @State private var editError: String?
    private var settings: Settings { model.settings }

    var body: some View {
        Divider()
        Toggle("Change modes automatically", isOn: Binding(get: { settings.scheduled }, set: { on in
            model.editSchedule { $0.scheduled = on }
        }))
        Picker("Timing", selection: Binding(get: { settings.solar }, set: { solar in
            model.editSchedule { $0.solar = solar }
        })) {
            Text("Fixed times").tag(false)
            Text("Sunrise & sunset").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if settings.solar { locationControls }
        Divider()
        let plan = model.schedule ?? Schedule(settings, at: Date())
        transitionList(plan)
        if let editError { hint(editError) }
        if settings.solar && !plan.usingSolar {
            hint(settings.site == nil ? "Using fixed times until you choose a location." : "No sunrise or sunset today. Using fixed times.")
        }
        if settings.scheduled && settings.enabled {
            Divider()
            Text("Next: \(plan.next.rawValue) at \(plan.date.formatted(date: .omitted, time: .shortened))")
        }
    }

    @ViewBuilder private func transitionList(_ plan: Schedule) -> some View {
        let slots = plan.today
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                        HStack(spacing: 6) {
                            if settings.solar, let sun = slot.change.sun {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(sun.rawValue)
                                    Text(slot.date, style: .time).font(.caption).foregroundStyle(.secondary)
                                }.frame(width: 105, alignment: .leading)
                            } else {
                                timePicker(slot.change, solar: plan.usingSolar)
                                    .frame(width: 105, alignment: .leading)
                            }
                            Picker("Mode \(index + 1)", selection: Binding(get: { slot.change.mode }, set: { mode in
                                editError = nil
                                model.editSchedule { settings in
                                    if let i = settings.transitions.firstIndex(where: { $0.id == slot.id }) {
                                        settings.transitions[i].mode = mode
                                    }
                                }
                            })) {
                                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden()
                            rowButton("chevron.up", "Move \(slot.change.mode.rawValue) earlier") {
                                swap(slot.id, slots[index - 1].id)
                            }.disabled(index == 0)
                            rowButton("chevron.down", "Move \(slot.change.mode.rawValue) later") {
                                swap(slot.id, slots[index + 1].id)
                            }.disabled(index == slots.count - 1)
                            rowButton("minus.circle", "Remove transition \(index + 1)") {
                                editError = nil
                                model.editSchedule { $0.removeTransition(slot.id) }
                            }.disabled(slots.count == 1)
                        }.frame(height: 32).id(slot.id)
                    }
                }.padding(.horizontal, 4)
            }
            .frame(height: CGFloat(min(slots.count, 6) * 36 - 4))
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: added) { _, id in if let id { reader.scrollTo(id, anchor: .center) } }
        }
        HStack {
            Button { add(nil) } label: { Label("Add transition", systemImage: "plus") }
            Spacer()
            if settings.solar {
                ForEach(SunEvent.allCases, id: \.self) { sun in
                    if !slots.contains(where: { $0.change.sun == sun }) {
                        Button("+ \(sun.rawValue)") { add(sun) }.controlSize(.small)
                    }
                }
            }
        }
        hint("Times sort automatically. Use the arrows to swap modes between times.")
    }

    private func rowButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 21, height: 26).contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityLabel(label).help(label)
    }

    private func add(_ sun: SunEvent?) {
        model.editSchedule { added = $0.addTransition(sun: sun) }
        editError = added == nil ? "No unused time available." : nil
    }

    private func swap(_ a: UUID, _ b: UUID) {
        editError = nil
        model.editSchedule { $0.swapModes(a, b) }
    }

    private func timePicker(_ change: Change, solar: Bool) -> some View {
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        func time(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute * 60)) }
        let binding = Binding(get: { time(change.time(solar: solar)) }, set: { date in
            let minute = Int(date.timeIntervalSince(start) / 60)
            model.editSchedule {
                editError = $0.retime(change.id, to: minute) ? nil : "That time is already used. Choose a different minute."
            }
        })
        return DatePicker("Time for \(change.mode.rawValue)", selection: binding, in: start...time(1439), displayedComponents: .hourAndMinute)
            .labelsHidden().datePickerStyle(.field)
    }

    private var entered: Site? {
        guard let lat = Double(latitude.replacingOccurrences(of: ",", with: ".")),
              let lon = Double(longitude.replacingOccurrences(of: ",", with: ".")) else { return nil }
        return Site(latitude: lat, longitude: lon)
    }

    @ViewBuilder private var locationControls: some View {
        if let site = settings.site {
            HStack {
                Text(String(format: "%.2f°, %.2f°", site.latitude, site.longitude)).monospacedDigit()
                Spacer()
                Button("Forget") { model.editSchedule { $0.site = nil } }.controlSize(.small)
            }
        }
        HStack {
            Button(location.busy ? "Locating…" : "Use my location") {
                location.request { site in model.editSchedule { $0.site = site } }
            }.disabled(location.busy)
            Button(manual ? "Cancel" : "Enter coordinates…") { manual.toggle() }
        }
        if manual {
            HStack {
                TextField("Latitude", text: $latitude)
                TextField("Longitude", text: $longitude)
                Button("Apply") {
                    guard let site = entered else { return }
                    model.editSchedule { $0.site = site }
                    manual = false
                }.disabled(entered == nil)
            }
            hint("Use decimal degrees, negative for south or west.")
        }
        if let error = location.error { hint(error) }
        else { hint("Papel calculates sun times on this Mac using one saved location.") }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private final class LocationRequest: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var error: String?
    @Published var busy = false
    private var completion: ((Site) -> Void)?
    private lazy var manager = CLLocationManager()

    func request(_ save: @escaping (Site) -> Void) {
        error = nil
        busy = true
        completion = save
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        defer { busy = false; completion = nil }
        guard let fix = locations.last, fix.horizontalAccuracy >= 0,
              let site = Site(latitude: (fix.coordinate.latitude * 100).rounded() / 100,
                              longitude: (fix.coordinate.longitude * 100).rounded() / 100) else {
            error = "No location found. Enter coordinates instead."
            return
        }
        completion?(site)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        busy = false
        completion = nil
        self.error = "Location unavailable. Enter coordinates or allow Papel in Location Services."
    }
}
