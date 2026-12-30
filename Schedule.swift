import Foundation

extension Settings {
    func resolve(at now: Date, calendar: Calendar = .current) -> Schedule? {
        scheduled ? Schedule(self, at: now, calendar: calendar) : nil
    }

    mutating func addTransition(sun: SunEvent? = nil) -> UUID? {
        if let sun, transitions.contains(where: { $0.sun == sun }) { return nil }
        let occupied = Set(transitions.flatMap { [$0.minute, $0.time(solar: true)] })
        let preferred: Int
        switch sun {
        case .sunrise: preferred = 420
        case .sunset: preferred = 1080
        case nil: preferred = [1380, 1200, 1320, 720].first { !occupied.contains($0) } ?? 480
        }
        guard let minute = (0..<1440).lazy.map({ (preferred + $0) % 1440 }).first(where: { !occupied.contains($0) }) else { return nil }
        let mode: Mode
        if sun == .sunrise { mode = .paper }
        else if sun == .sunset { mode = .sunset }
        else if minute >= 1380 { mode = .red }
        else if minute >= 1320 { mode = .ember }
        else if minute >= 1080 { mode = .amber }
        else { mode = .color }
        let change = Change(minute: minute, mode: mode, sun: sun)
        transitions.append(change)
        return change.id
    }

    mutating func removeTransition(_ id: UUID) {
        guard transitions.count > 1 else { return }
        transitions.removeAll { $0.id == id }
    }

    mutating func swapModes(_ first: UUID, _ second: UUID) {
        guard let a = transitions.firstIndex(where: { $0.id == first }),
              let b = transitions.firstIndex(where: { $0.id == second }) else { return }
        let mode = transitions[a].mode
        transitions[a].mode = transitions[b].mode
        transitions[b].mode = mode
    }

    mutating func retime(_ id: UUID, to minute: Int) -> Bool {
        guard (0..<1440).contains(minute), let i = transitions.firstIndex(where: { $0.id == id }),
              !transitions.contains(where: { $0.id != id && ($0.minute == minute || $0.solarMinute == minute) }) else { return false }
        if solar && site != nil && transitions[i].solarMinute != nil { transitions[i].solarMinute = minute }
        else { transitions[i].minute = minute }
        return true
    }
}

struct Schedule {
    struct Slot: Identifiable {
        let change: Change
        let date: Date
        var id: UUID { change.id }
    }

    let current: Mode
    let next: Mode
    let date: Date
    let usingSolar: Bool
    let today: [Slot]

    init(_ settings: Settings, at now: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let site = settings.solar ? settings.site : nil

        func solarTimes(_ day: Date) -> (Date, Date)? {
            guard let site else { return nil }
            let midnight = Date(timeIntervalSince1970: floor(day.timeIntervalSince1970 / 86400) * 86400)
            var sunrise: Date?
            var sunset: Date?
            for offset in -2...2 {
                let base = midnight.addingTimeInterval(Double(offset) * 86400)
                guard let times = Self.sunTimes(utcMidnight: base, latitude: site.latitude, longitude: site.longitude) else { continue }
                if calendar.isDate(times.0, inSameDayAs: day) { sunrise = times.0 }
                if calendar.isDate(times.1, inSameDayAs: day) { sunset = times.1 }
            }
            guard let rise = sunrise, let set = sunset, rise < set else { return nil }
            return (rise, set)
        }

        func slots(_ day: Date, sun: (Date, Date)?) -> [Slot] {
            settings.transitions.map { change in
                let time: Date
                if let sun, let anchor = change.sun {
                    time = anchor == .sunrise ? sun.0 : sun.1
                } else {
                    let minute = change.time(solar: sun != nil)
                    let clock = DateComponents(hour: minute / 60, minute: minute % 60)
                    time = calendar.nextDate(after: day.addingTimeInterval(-1), matching: clock,
                                             matchingPolicy: .nextTime, repeatedTimePolicy: .first)!
                }
                return Slot(change: change, date: time)
            }.sorted {
                if $0.date == $1.date { return $0.change.minute < $1.change.minute }
                return $0.date < $1.date
            }
        }

        func adjacent(_ offset: Int) -> [Slot] {
            let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: start)!)
            return slots(day, sun: solarTimes(day))
        }

        let sun = solarTimes(start)
        usingSolar = sun != nil
        today = slots(start, sun: sun)
        current = (today.last { $0.date <= now } ?? adjacent(-1).last!).change.mode
        let upcoming = today.last!.date > now ? today : adjacent(1)
        let nextDate = upcoming.first { $0.date > now }!.date
        // A spring-forward gap can put multiple wall-clock times at the same instant.
        next = upcoming.last { $0.date == nextDate }!.change.mode
        date = nextDate
    }

    private static func sunTimes(utcMidnight: Date, latitude: Double, longitude: Double) -> (Date, Date)? {
        let radians = Double.pi / 180
        let julian = utcMidnight.timeIntervalSince1970 / 86400 + 2440587.5
        let century = (julian + 0.5 - 2451545) / 36525
        let meanLongitude = (280.46646 + century * (36000.76983 + century * 0.0003032))
            .truncatingRemainder(dividingBy: 360)
        let anomaly = (357.52911 + century * (35999.05029 - 0.0001537 * century)) * radians
        let eccentricity = 0.016708634 - century * (0.000042037 + 0.0000001267 * century)
        let center = sin(anomaly) * (1.914602 - century * (0.004817 + 0.000014 * century))
            + sin(2 * anomaly) * (0.019993 - 0.000101 * century) + sin(3 * anomaly) * 0.000289
        let omega = (125.04 - 1934.136 * century) * radians
        let longitudeSun = (meanLongitude + center - 0.00569 - 0.00478 * sin(omega)) * radians
        let arcSeconds = 21.448 - century * (46.815 + century * (0.00059 - century * 0.001813))
        let obliquity = (23 + (26 + arcSeconds / 60) / 60 + 0.00256 * cos(omega)) * radians
        let declination = asin(sin(obliquity) * sin(longitudeSun))
        let y = pow(tan(obliquity / 2), 2)
        let l = meanLongitude * radians
        let equation = 4 / radians * (y * sin(2 * l) - 2 * eccentricity * sin(anomaly)
            + 4 * eccentricity * y * sin(anomaly) * cos(2 * l)
            - 0.5 * y * y * sin(4 * l) - 1.25 * eccentricity * eccentricity * sin(2 * anomaly))
        let lat = latitude * radians
        let cosine = (cos(90.833 * radians) / (cos(lat) * cos(declination))) - tan(lat) * tan(declination)
        guard cosine.isFinite, (-1...1).contains(cosine) else { return nil }
        let hourAngle = acos(cosine) / radians
        let noon = 720 - 4 * longitude - equation
        return (utcMidnight.addingTimeInterval((noon - 4 * hourAngle) * 60),
                utcMidnight.addingTimeInterval((noon + 4 * hourAngle) * 60))
    }
}
