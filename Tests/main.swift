import Foundation

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(secondsFromGMT: 0)!
let iso = ISO8601DateFormatter()
func instant(_ date: String) -> Date { iso.date(from: date)! }
let day = instant("2026-03-20T00:00:00Z")
var state = Settings()
assert(state.resolve(at: day) == nil)
state.scheduled = true
for (minute, expected) in [(0, Mode.red), (419, .red), (420, .paper), (1079, .paper), (1080, .sunset),
                           (1200, .amber), (1320, .ember), (1379, .ember), (1380, .red), (1439, .red)] {
    let now = day.addingTimeInterval(Double(minute * 60))
    let plan = state.resolve(at: now, calendar: utc)!
    assert(plan.current == expected && plan.date > now)
}
var eastern = utc
eastern.timeZone = TimeZone(identifier: "America/New_York")!
state.transitions[0].minute = 150
assert(state.resolve(at: instant("2026-03-08T06:00:00Z"), calendar: eastern)?.date == instant("2026-03-08T07:00:00Z"))
state.transitions[0].minute = 420
state.solar = true
let noon = instant("2026-03-20T12:00:00Z")
assert(state.resolve(at: noon, calendar: utc)?.usingSolar == false)
assert(Site(latitude: 91, longitude: 0) == nil && Site(latitude: 0, longitude: .nan) == nil)
state.site = Site(latitude: 51.4779, longitude: 0)
let plan = state.resolve(at: noon, calendar: utc)!
assert(plan.usingSolar && plan.current == .paper && plan.next == .sunset)
assert(abs(plan.date.timeIntervalSince(instant("2026-03-20T18:13:00Z"))) < 300)
for (hour, expected) in [(19, Mode.sunset), (20, .amber), (22, .ember), (23, .red)] {
    let now = day.addingTimeInterval(Double(hour * 3600))
    assert(state.resolve(at: now, calendar: utc)?.current == expected)
}
let extra = state.addTransition()!
assert(state.retime(extra, to: 60))
assert(!state.retime(extra, to: 1380))
assert(!state.retime(extra, to: 1440))
let night = state.resolve(at: instant("2026-03-20T23:00:00Z"), calendar: utc)!
assert(night.current == .red && night.next == .color && night.date == instant("2026-03-21T01:00:00Z"))
let red = state.transitions.first { $0.mode == .red }!.id
state.swapModes(extra, red)
state = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(state))
let reordered = state.resolve(at: night.date, calendar: utc)!
assert(reordered.current == .red && reordered.next == .paper)
state.swapModes(extra, red)
state.removeTransition(extra)
let rise = state.transitions.first { $0.sun == .sunrise }!.id
state.removeTransition(rise)
assert(state.resolve(at: noon, calendar: utc)?.current == .red)
assert(state.addTransition(sun: .sunrise) != nil)
assert(state.addTransition(sun: .sunrise) == nil)
assert(state.resolve(at: noon, calendar: utc)?.current == .paper)
state.site = Site(latitude: 69.65, longitude: 18.96)
let polar = state.resolve(at: instant("2026-06-21T12:00:00Z"), calendar: utc)!
assert(!polar.usingSolar && polar.date == instant("2026-06-21T18:00:00Z"))

let legacy = Data(#"{"enabled":true,"mode":"Newsprint","scheduled":true,"changes":[{"minute":420,"mode":"Newsprint"},{"minute":1080,"mode":"Mac 1984"},{"minute":1320,"mode":"Ember"}],"adjustments":{"":{"Paper":{"warmth":0.18,"matte":0.3,"grain":0.22,"red":0,"dimming":0,"halftone":0.5}}}}"#.utf8)
state = try JSONDecoder().decode(Settings.self, from: legacy)
assert(state.mode == .paper && state.transitions.map(\.mode) == [.paper, .grayscale, .ember, .red])
assert(state.transitions.map(\.minute) == [420, 1080, 1320, 1380])
state.removeTransition(state.transitions.last!.id)
state = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(state))
assert(state.transitions.map(\.mode) == [.paper, .grayscale, .ember])
for change in state.transitions { state.removeTransition(change.id) }
let single = state.resolve(at: noon, calendar: utc)!
assert(single.current == .ember && single.date == instant("2026-03-20T22:00:00Z"))
assert(state.filter(for: "internal").warmth == 0.18 && state.filter(for: "internal").contrast == 0.5)
state.setFilter(Filter(grain: 0.2), for: "external")
state.setFilter(Filter(grain: 0.6), for: "")
state.favorites[2] = .red
state.saturation = 0.91
assert(state.saturation == 0.9)
state.saturation = 0.99
assert(state.desaturation == 0)
state.saturation = 0.4
state = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(state))
assert(state.filter(for: "external").grain == 0.2 && state.favorites[2] == .red)
assert(state.filter(for: "internal").grain == 0.6 && state.desaturation == 0.6)
state.setFilter(nil, for: "")
assert(state.filter(for: "external").grain == 0.2 && state.saturation == Mode.paper.saturation)
state.setFilter(nil, for: "external")
assert(state.filter(for: "external") == Mode.paper.filter)
state.mode = .grayscale
assert(state.desaturation == 1)
state.intensity = 0.5
assert(state.desaturation == 0.5)
state.enabled = false
assert(state.desaturation == 0)

let samples = (0...255).map { Float($0) / 255 }
for mode in Mode.allCases {
    let filter = mode.filter
    assert(filter.scaled(by: 0) == Filter() && filter.scaled(by: 1) == filter)
    let curve = Renderer.transfer(samples, filter: filter, multiplier: 1)
    assert(curve.first == 0 && zip(curve, curve.dropFirst()).allSatisfy { $0 < $1 })
}
let bright = Renderer.transfer(samples, filter: Filter(warmth: 1), multiplier: 1)
assert(bright == samples)
let dim = Renderer.transfer(samples, filter: Filter(dimming: 0.5), multiplier: 1)
assert(abs(dim.last! - 0.6) < 0.001)
let contrast = Renderer.transfer(samples, filter: Filter(contrast: 1), multiplier: 1)
assert(contrast[64] < samples[64] && contrast[192] > samples[192])
let frame = Renderer.interpolate(Filter(), Filter(warmth: 1, grain: 0.5, contrast: 1), progress: 0.5)
assert(frame.warmth == 0.5 && frame.grain == 0.25 && frame.contrast == 0.75)
print("Passed: manual, DST, solar and polar schedules; migration, overrides and shortcuts; saturation, contrast, brightness and transitions")
