import Foundation

struct Filter: Codable, Equatable {
    var warmth = 0.0
    var dimming = 0.0
    var matte = 0.0
    var grain = 0.0
    var red = 0.0
    var contrast = 0.5

    var brightness: Double {
        get { 1 - dimming }
        set { dimming = 1 - newValue }
    }

    func scaled(by amount: Double) -> Filter {
        if amount == 1 { return self }
        return Filter(warmth: warmth * amount, dimming: dimming * amount, matte: matte * amount,
                      grain: grain * amount, red: red * amount, contrast: 0.5 + (contrast - 0.5) * amount)
    }
}

extension Filter {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        warmth = try values.decode(Double.self, forKey: .warmth)
        dimming = try values.decode(Double.self, forKey: .dimming)
        matte = try values.decode(Double.self, forKey: .matte)
        grain = try values.decode(Double.self, forKey: .grain)
        red = try values.decode(Double.self, forKey: .red)
        contrast = try values.decodeIfPresent(Double.self, forKey: .contrast) ?? 0.5
    }
}

enum Mode: String, Codable, CaseIterable {
    case paper = "Paper", color = "Color", grayscale = "Grayscale"
    case sunset = "Sunset", amber = "Amber", ember = "Ember", red = "Red"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        switch name {
        case "Mac 1984": self = .grayscale
        case "Newsprint": self = .paper
        default:
            guard let mode = Mode(rawValue: name) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown display mode: \(name)")
            }
            self = mode
        }
    }

    var filter: Filter {
        switch self {
        case .paper: return Filter(warmth: 0.15, matte: 0.30, grain: 0.30, contrast: 0.55)
        case .color, .grayscale: return Filter()
        case .sunset: return Filter(warmth: 0.55, dimming: 0.06, contrast: 0.68)
        case .amber: return Filter(warmth: 0.9, contrast: 0.89)
        case .ember: return Filter(warmth: 0.5, red: 0.52, contrast: 0.8)
        case .red: return Filter(red: 1, contrast: 0.93)
        }
    }

    var saturation: Double {
        switch self {
        case .paper: return 0.7
        case .grayscale: return 0
        default: return 1
        }
    }
}

enum SunEvent: String, Codable, CaseIterable {
    case sunrise = "Sunrise", sunset = "Sunset"
}

struct Change: Codable, Identifiable {
    var id = UUID()
    var minute: Int
    var mode: Mode
    var sun: SunEvent?
    var solarMinute: Int?

    func time(solar: Bool) -> Int { solar ? solarMinute ?? minute : minute }
}

struct Site: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }
}

struct Settings: Codable {
    var enabled = false
    var mode = Mode.paper
    var scheduled = false
    var transitions = [
        Change(minute: 420, mode: .paper, sun: .sunrise),
        Change(minute: 1080, mode: .sunset, sun: .sunset),
        Change(minute: 1200, mode: .amber),
        Change(minute: 1320, mode: .ember),
        Change(minute: 1380, mode: .red)
    ]
    var adjustments: [String: [String: Filter]] = [:]
    var intensity = 1.0
    var favorites: [Int: Mode] = [:]
    var solar = false
    var site: Site?
    private var saturations: [String: Double] = [:]

    var saturation: Double {
        get { saturations[mode.rawValue] ?? mode.saturation }
        // macOS clamps any nonzero grayscale intensity to at least 10%.
        set { saturations[mode.rawValue] = newValue >= 0.95 ? 1 : min(0.9, max(0, newValue)) }
    }

    var desaturation: Double { enabled ? (1 - saturation) * intensity : 0 }

    func filter(for screen: String) -> Filter {
        adjustments[screen]?[mode.rawValue] ?? adjustments[""]?[mode.rawValue] ?? mode.filter
    }

    mutating func setFilter(_ filter: Filter?, for screen: String) {
        adjustments[screen, default: [:]][mode.rawValue] = filter
        if adjustments[screen]?.isEmpty == true { adjustments[screen] = nil }
        if filter == nil && screen.isEmpty { saturations[mode.rawValue] = nil }
    }
}

extension Settings {
    private enum OldKeys: CodingKey { case changes, solarNight }
    private struct OldChange: Decodable {
        let minute: Int
        let mode: Mode
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        mode = try values.decode(Mode.self, forKey: .mode)
        scheduled = try values.decode(Bool.self, forKey: .scheduled)
        var saved: [Change]
        if values.contains(.transitions) {
            saved = try values.decode([Change].self, forKey: .transitions)
        } else {
            let old = try decoder.container(keyedBy: OldKeys.self)
            let rows = try old.decode([OldChange].self, forKey: .changes)
            saved = rows.map { Change(minute: $0.minute, mode: $0.mode) }
            if saved.count == 3 {
                saved[0].sun = .sunrise
                saved[1].sun = .sunset
                if let night = try old.decodeIfPresent(Int.self, forKey: .solarNight), (0..<1440).contains(night) {
                    saved[2].solarMinute = night
                }
                if !saved.contains(where: { $0.mode == .red }), saved[2].minute < 1380,
                   saved[2].time(solar: true) < 1380 {
                    saved.append(Change(minute: 1380, mode: .red))
                }
            }
        }
        if !saved.isEmpty, Set(saved.map(\.id)).count == saved.count,
           Set(saved.map(\.minute)).count == saved.count,
           saved.allSatisfy({ (0..<1440).contains($0.minute) && (0..<1440).contains($0.time(solar: true)) }) {
            transitions = saved
        }
        adjustments = try values.decode([String: [String: Filter]].self, forKey: .adjustments)
        for screen in Array(adjustments.keys) {
            adjustments[screen] = adjustments[screen]?.filter { Mode(rawValue: $0.key) != nil }
            if adjustments[screen]?.isEmpty == true { adjustments[screen] = nil }
        }
        intensity = min(1, max(0, try values.decodeIfPresent(Double.self, forKey: .intensity) ?? 1))
        favorites = try values.decodeIfPresent([Int: Mode].self, forKey: .favorites) ?? [:]
        saturations = try values.decodeIfPresent([String: Double].self, forKey: .saturations) ?? [:]
        site = try values.decodeIfPresent(Site.self, forKey: .site)
        solar = try values.decodeIfPresent(Bool.self, forKey: .solar) ?? false
    }
}
