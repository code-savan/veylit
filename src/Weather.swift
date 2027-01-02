// Today's weather, off until you turn it on. The icon and temperature sit at the two ends of the closed
// island all the time; the open island has a strip with a moving sky.
// Forecasts come from Open-Meteo (open-meteo.com, CC BY 4.0). It's only sent the text of a
// city search and the rough position of the city shown. See Place.swift for where you are.

import AppKit
import SwiftUI

struct WeatherCity: Codable, Equatable, Identifiable {
    var name: String, region: String, latitude: Double, longitude: Double
    var id: String { "\(latitude),\(longitude)" }
    var full: String { region.isEmpty ? name : "\(name), \(region)" }
}

enum Sky: String, Codable, Equatable {
    case clear, partly, cloudy, fog, drizzle, rain, snow, thunder

    init(code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partly
        case 45, 48: self = .fog
        case 51...57: self = .drizzle
        case 61...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .thunder
        default: self = .cloudy
        }
    }
    func title(day: Bool) -> String {
        switch self {
        case .clear: return day ? "Sunny" : "Clear"
        case .partly: return "Partly cloudy"
        case .cloudy: return "Cloudy"
        case .fog: return "Foggy"
        case .drizzle: return "Drizzle"
        case .rain: return "Rain"
        case .snow: return "Snow"
        case .thunder: return "Thunderstorms"
        }
    }
    func symbol(day: Bool) -> String {
        switch self {
        case .clear: return day ? "sun.max.fill" : "moon.stars.fill"
        case .partly: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .thunder: return "cloud.bolt.rain.fill"
        }
    }
    func colors(day: Bool) -> [Color] {
        func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        switch (self, day) {
        case (.clear, true): return [c(0.11, 0.38, 0.75), c(0.28, 0.58, 0.88)]
        case (.partly, true): return [c(0.16, 0.38, 0.66), c(0.36, 0.55, 0.74)]
        case (.clear, false), (.partly, false): return [c(0.03, 0.05, 0.16), c(0.11, 0.14, 0.32)]
        case (.cloudy, true), (.fog, true): return [c(0.29, 0.35, 0.43), c(0.42, 0.48, 0.55)]
        case (.snow, true): return [c(0.31, 0.40, 0.52), c(0.46, 0.55, 0.65)]
        case (.drizzle, true), (.rain, true): return [c(0.15, 0.22, 0.32), c(0.27, 0.36, 0.47)]
        case (.thunder, _): return [c(0.08, 0.09, 0.17), c(0.19, 0.20, 0.31)]
        default: return [c(0.07, 0.09, 0.15), c(0.16, 0.19, 0.27)]
        }
    }
}

struct WeatherHour: Codable, Equatable, Identifiable {
    var date: Date, temperature: Double, sky: Sky, day: Bool, rainChance: Int
    var id: Date { date }
}

struct WeatherDay: Codable, Equatable, Identifiable {
    var date: Date, high: Double, low: Double, sky: Sky, rainChance: Int      // date: midnight in the city
    var id: Date { date }
}

/// Always kept in Celsius; converted when shown.
struct WeatherReading: Codable, Equatable {
    var temperature: Double, feelsLike: Double, high: Double, low: Double
    var rainChance: Int?
    var sky: Sky
    var day: Bool
    var date: Date
    var hours: [WeatherHour] = []
    var offset = 0      // the city's time zone, in seconds from GMT
    var days: [WeatherDay]?

    /// From today in the city.
    func daysAhead(_ now: Date = Date()) -> [WeatherDay] { (days ?? []).filter { $0.date.addingTimeInterval(86400) > now } }
    func label(_ day: WeatherDay, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale).weekday(.abbreviated)
        style.timeZone = TimeZone(secondsFromGMT: offset) ?? .current
        return day.date.addingTimeInterval(12 * 3600).formatted(style)     // noon, so a clock change can't shift the day
    }

    /// From the hour we're in now.
    func hoursAhead(_ now: Date = Date()) -> [WeatherHour] { hours.filter { $0.date.addingTimeInterval(3600) > now } }
    /// The hour on the city's own clock.
    func label(_ hour: WeatherHour, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale).hour()
        style.timeZone = TimeZone(secondsFromGMT: offset) ?? .current
        return hour.date.formatted(style)
    }

    static func parse(_ data: Data, now: Date = Date()) -> WeatherReading? {
        struct Reply: Decodable {
            struct Current: Decodable { var temperature_2m, apparent_temperature: Double; var weather_code, is_day: Int }
            struct Daily: Decodable { var time: [Double]?; var weather_code: [Int?]?; var temperature_2m_max, temperature_2m_min: [Double?]; var precipitation_probability_max: [Double?]? }
            struct Hourly: Decodable { var time: [Double]; var temperature_2m: [Double?]; var weather_code, is_day: [Int?]; var precipitation_probability: [Double?]? }
            var current: Current, daily: Daily, hourly: Hourly?, utc_offset_seconds: Int?
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: data),
              let high = r.daily.temperature_2m_max.first ?? nil, let low = r.daily.temperature_2m_min.first ?? nil else { return nil }
        let chance = (r.daily.precipitation_probability_max?.first ?? nil).map { Int($0.rounded()) }
        var hours: [WeatherHour] = []
        if let h = r.hourly {
            for i in 0..<min(h.time.count, h.temperature_2m.count, h.weather_code.count, h.is_day.count) {
                guard let temperature = h.temperature_2m[i], let code = h.weather_code[i] else { continue }
                let rain = h.precipitation_probability.flatMap { i < $0.count ? $0[i] : nil } ?? 0
                hours.append(WeatherHour(date: Date(timeIntervalSince1970: h.time[i]), temperature: temperature, sky: Sky(code: code), day: h.is_day[i] == 1, rainChance: Int(rain.rounded())))
            }
        }
        var days: [WeatherDay] = []
        if let times = r.daily.time, let codes = r.daily.weather_code {
            for i in 0..<min(times.count, codes.count, r.daily.temperature_2m_max.count, r.daily.temperature_2m_min.count) {
                guard let code = codes[i], let high = r.daily.temperature_2m_max[i], let low = r.daily.temperature_2m_min[i] else { continue }
                let rain = r.daily.precipitation_probability_max.flatMap { i < $0.count ? $0[i] : nil } ?? 0
                days.append(WeatherDay(date: Date(timeIntervalSince1970: times[i]), high: high, low: low, sky: Sky(code: code), rainChance: Int(rain.rounded())))
            }
        }
        return WeatherReading(temperature: r.current.temperature_2m, feelsLike: r.current.apparent_temperature, high: high, low: low,
                              rainChance: chance, sky: Sky(code: r.current.weather_code), day: r.current.is_day == 1, date: now, hours: hours, offset: r.utc_offset_seconds ?? 0, days: days)
    }
}

@MainActor @Observable
final class WeatherModel {
    static let shared = WeatherModel()
    var enabled = P.bool("weather", false) { didSet { P.set(enabled, "weather"); refresh() } }
    var fahrenheit = P.bool("weatherFahrenheit", Locale.current.measurementSystem == .us) { didSet { P.set(fahrenheit, "weatherFahrenheit") } }
    /// The city is wherever this Mac is, rather than one that was chosen.
    var follows = P.bool("weatherFollows", false) { didSet { if follows != oldValue { P.set(follows, "weatherFollows"); refresh() } } }
    private(set) var city: WeatherCity? = WeatherModel.load("weatherCity")
    private(set) var reading: WeatherReading? = WeatherModel.load("weatherReading")
    private(set) var failed = false
    private(set) var now = Date()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastTry = Date.distantPast

    /// At the ends of the closed island.
    var inIsland: Bool { enabled && city != nil }
    /// A reading too old to pass for the weather now.
    var current: WeatherReading? { reading.flatMap { now.timeIntervalSince($0.date) < 3 * 3600 ? $0 : nil } }
    static let wing: CGFloat = 38
    static let rowHeight: CGFloat = 58, hoursHeight: CGFloat = 72
    static let dayHeight: CGFloat = 26
    /// Opened with a click. The week takes the place of the tab's card until it's clicked again, a tab is chosen, or the island closes.
    var weekOpen = false
    private var dropping: Bool { IslandModel.shared.dropTargeted && P.drop }
    /// The open island shows weather in the Today tab only. The closed one always does.
    var showsStrip: Bool { enabled && IslandModel.shared.tab == .today }
    var showsWeek: Bool { weekOpen && showsStrip && !dropping && city != nil && current?.daysAhead().isEmpty == false }
    var showsHours: Bool { showsStrip && !dropping && city != nil && current?.hours.isEmpty == false }
    var weekHeight: CGFloat { showsWeek ? CGFloat(current?.daysAhead().count ?? 0) * Self.dayHeight + 10 : 0 }
    var stripHeight: CGFloat { Self.rowHeight + (showsHours ? Self.hoursHeight : 0) + weekHeight }
    func toggleWeek() {
        guard city != nil, current?.daysAhead().isEmpty == false else { return }
        withAnimation(Motion.pick(Motion.grow)) { weekOpen.toggle() }
    }
    var wing: CGFloat { inIsland ? Self.wing : 0 }
    var stripSpace: CGFloat { showsStrip ? stripHeight + Space.cardTop : 0 }

    func degrees(_ celsius: Double) -> String { Self.degrees(celsius, fahrenheit: fahrenheit) }
    nonisolated static func degrees(_ celsius: Double, fahrenheit: Bool) -> String {
        "\(Int((fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()))°"
    }

    func start() {
        refresh()
        let t = Timer(timeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { WeatherModel.shared.tick() } }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    /// A new forecast every 20 minutes, or two minutes after one that failed.
    private func tick() {
        guard enabled, city != nil || follows else { return }
        if Date().timeIntervalSince(reading?.date ?? .distantPast) > 3 * 3600 { now = Date() }
        if Date().timeIntervalSince(lastTry) >= (failed ? 120 : 1200) { refresh() }
    }

    func choose(_ new: WeatherCity?) {
        task?.cancel()
        if follows { follows = false; task?.cancel() }
        withAnimation(Motion.pick(Motion.morph)) { city = new; reading = nil; failed = false }
        Self.save(new, "weatherCity"); Self.save(reading, "weatherReading")
        refresh()
    }

    func refresh() {
        task?.cancel()
        guard enabled, city != nil || follows else { return }
        lastTry = Date()
        task = Task {
            // Until somewhere new has its forecast, the last place stays, name and weather together.
            let place = follows ? await Place.shared.find(last: city) ?? city : city
            guard !Task.isCancelled, let place else { return }
            let data = await Self.get("https://api.open-meteo.com/v1/forecast", [
                "latitude": String(format: "%.2f", place.latitude), "longitude": String(format: "%.2f", place.longitude),
                "current": "temperature_2m,apparent_temperature,weather_code,is_day",
                "hourly": "temperature_2m,weather_code,is_day,precipitation_probability", "forecast_hours": "24", "timeformat": "unixtime",
                "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max", "timezone": "auto", "forecast_days": "7"])
            guard !Task.isCancelled else { return }
            now = Date()
            guard let fresh = data.flatMap({ WeatherReading.parse($0) }) else { failed = true; return }
            show(fresh, in: place)
            Self.save(city, "weatherCity"); Self.save(fresh, "weatherReading")
        }
    }
    func show(_ fresh: WeatherReading, in place: WeatherCity? = nil) {
        withAnimation(Motion.pick(.easeInOut(duration: 0.6))) { if let place, place != city { city = place }; now = Date(); reading = fresh; failed = false }
    }

    /// nil when the search couldn't be made.
    static func search(_ text: String) async -> [WeatherCity]? {
        await get("https://geocoding-api.open-meteo.com/v1/search", ["name": text, "count": "6", "format": "json"]).flatMap(cities)
    }
    nonisolated static func cities(_ data: Data) -> [WeatherCity]? {
        struct Reply: Decodable {
            struct Place: Decodable { var name: String; var latitude, longitude: Double; var admin1, country: String? }
            var results: [Place]?
        }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.results.map { places in
            places.map { WeatherCity(name: $0.name, region: [$0.admin1, $0.country].compactMap { $0 }.joined(separator: ", "), latitude: $0.latitude, longitude: $0.longitude) }
        } ?? ((try? JSONDecoder().decode(Reply.self, from: data)) == nil ? nil : [])
    }

    /// Stands in for the internet in tests.
    nonisolated(unsafe) static var testReply: ((_ address: String, _ query: [String: String]) -> Data?)?
    private static func get(_ address: String, _ query: [String: String]) async -> Data? {
        if let testReply { return testReply(address, query) }
        var url = URLComponents(string: address)!
        url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.httpCookieStorage = nil
        let session = URLSession(configuration: c); defer { session.finishTasksAndInvalidate() }
        guard let link = url.url, let (data, reply) = try? await session.data(from: link), (reply as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
    private static func load<T: Decodable>(_ key: String) -> T? { P.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private static func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { P.set(data, key) } else { P.defaults.removeObject(forKey: key) }
    }
}

// MARK: - Closed island

struct WeatherIcon: View {
    var size: CGFloat = 12.5
    var body: some View {
        let r = WeatherModel.shared.current
        Image(systemName: r.map { $0.sky.symbol(day: $0.day) } ?? "cloud.fill")
            .symbolRenderingMode(.multicolor).font(.system(size: size, weight: .semibold))
            .foregroundStyle(Ink.primary).opacity(r == nil ? 0.4 : 1)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityLabel(r.map { $0.sky.title(day: $0.day) } ?? "Weather not available")
    }
}
struct WeatherDegrees: View {
    var body: some View {
        let w = WeatherModel.shared
        Text(w.current.map { w.degrees($0.temperature) } ?? "–°")
            .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(w.current == nil ? Ink.tertiary : Ink.primary).contentTransition(.numericText())
    }
}
/// Either side of the camera housing while the island says something else.
struct WeatherEnds: View {
    var body: some View {
        if WeatherModel.shared.inIsland {
            HStack { WeatherIcon(); Spacer(); WeatherDegrees() }.padding(.horizontal, 22)
        }
    }
}

// MARK: - Open island

struct WeatherStrip: View {
    var body: some View {
        let w = WeatherModel.shared, r = w.current
        VStack(spacing: 0) {
            line(w, r).padding(.horizontal, Space.m).frame(height: WeatherModel.rowHeight)
            if let r, w.showsHours { HourRow(reading: r).frame(height: WeatherModel.hoursHeight).transition(.opacity) }
            if let r, w.showsWeek { WeekList(reading: r).padding(.top, 10).frame(height: w.weekHeight, alignment: .top).transition(.opacity) }
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(r == nil ? 0 : 0.45), radius: 2, y: 0.5)
        .frame(height: w.stripHeight, alignment: .top).clipped()
        .background {
            if let r {
                SkyView(sky: r.sky, day: r.day).id("\(r.sky)\(r.day)").transition(.opacity)
                    .mask { LinearGradient(stops: Self.fade(over: w.stripHeight + Self.above + Self.below), startPoint: .top, endPoint: .bottom) }
                    .padding(.horizontal, -(IslandModel.shared.cardInset + IslandModel.shared.flare))
                    .padding(.top, -Self.above).padding(.bottom, -Self.below)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { w.toggleWeek() }
        .help(w.city == nil ? "" : (w.weekOpen ? "Click to close the week" : "Click for the week") + " · Weather data by Open-Meteo.com")
        .accessibilityAction(named: w.weekOpen ? "Close the week" : "Show the week") { w.toggleWeek() }
    }

    /// The sky has no edges of its own: it reaches the sides of the island, and melts into the black
    /// behind the tabs above and whatever is below.
    static let above: CGFloat = 46, below: CGFloat = 44
    /// Eased, so there's no line where it starts or stops.
    private static func fade(over height: CGFloat) -> [Gradient.Stop] { (0...32).map { i in
        let p = Double(i) / 32, up = min(0.42, 92 / height), down = min(0.5, 110 / height)
        func ease(_ v: Double) -> Double { let x = max(0, min(1, v)); return x * x * (3 - 2 * x) }
        return .init(color: .black.opacity(ease(p / up) * ease((1 - p) / down)), location: p)
    } }

    private func line(_ w: WeatherModel, _ r: WeatherReading?) -> some View {
        HStack(spacing: Space.m) {
            if let city = w.city {
                Text(r.map { w.degrees($0.temperature) } ?? "–°").font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText()).fixedSize()
                VStack(alignment: .leading, spacing: 1) {
                    Text(city.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(r.map { "\($0.sky.title(day: $0.day)) · Feels like \(w.degrees($0.feelsLike))" } ?? (w.failed ? "Can't get the weather right now" : "Getting the weather…"))
                        .font(.system(size: 11.5)).opacity(0.85).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let r {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("H \(w.degrees(r.high))  L \(w.degrees(r.low))").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        if let chance = r.rainChance {
                            Label("\(chance)%", systemImage: "drop.fill").font(.system(size: 11)).opacity(0.85).monospacedDigit()
                                .accessibilityLabel("\(chance) percent chance of rain or snow")
                        }
                    }.fixedSize()
                    if r.days?.isEmpty == false {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.6).rotationEffect(.degrees(w.showsWeek ? 180 : 0)).accessibilityHidden(true)
                    }
                }
            } else {
                WeatherIcon(size: 18)
                Text("See today's weather here").font(.system(size: 13, weight: .medium))
                Spacer()
                Button("Choose City") { AppDelegate.shared?.openSettings(pane: .today) }.buttonStyle(ChipButtonStyle())
            }
        }
    }
}

/// Seven days. Each bar shows where that day's low and high fall within the week's.
private struct WeekList: View {
    let reading: WeatherReading
    /// Blue through green and yellow to red, by how warm it really is.
    static func color(_ celsius: Double) -> Color {
        let stops: [(Double, Double, Double, Double)] = [(-15, 0.42, 0.52, 0.98), (0, 0.38, 0.74, 0.98), (10, 0.42, 0.86, 0.72), (18, 0.80, 0.86, 0.38), (25, 1.0, 0.74, 0.27), (33, 0.98, 0.42, 0.28)]
        guard celsius > stops[0].0 else { return Color(red: stops[0].1, green: stops[0].2, blue: stops[0].3) }
        for (a, b) in zip(stops, stops.dropFirst()) where celsius <= b.0 {
            let k = (celsius - a.0) / (b.0 - a.0)
            return Color(red: a.1 + (b.1 - a.1) * k, green: a.2 + (b.2 - a.2) * k, blue: a.3 + (b.3 - a.3) * k)
        }
        return Color(red: stops.last!.1, green: stops.last!.2, blue: stops.last!.3)
    }
    var body: some View {
        let w = WeatherModel.shared, days = reading.daysAhead()
        let bottom = days.map(\.low).min() ?? 0, span = max(1, (days.map(\.high).max() ?? 1) - bottom)
        VStack(spacing: 0) {
            ForEach(days) { day in
                let today = day.id == days.first?.id
                HStack(spacing: Space.s) {
                    Text(today ? "Today" : reading.label(day)).font(.system(size: 12.5, weight: today ? .bold : .semibold)).frame(width: 46, alignment: .leading)
                    Image(systemName: day.sky.symbol(day: true)).symbolRenderingMode(.multicolor).font(.system(size: 13, weight: .semibold)).frame(width: 22)
                    Text(day.rainChance >= 10 ? "\(day.rainChance)%" : "").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color(red: 0.62, green: 0.87, blue: 1)).frame(width: 34, alignment: .leading)
                    Text(w.degrees(day.low)).opacity(0.7).frame(width: 36, alignment: .trailing)
                    GeometryReader { geo in
                        let from = (day.low - bottom) / span * geo.size.width, to = (day.high - bottom) / span * geo.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(.black.opacity(0.22))
                            Capsule().fill(LinearGradient(colors: [Self.color(day.low), Self.color(day.high)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(5, to - from)).offset(x: min(from, geo.size.width - 5))
                            if today {
                                let now = max(0, min(1, (reading.temperature - bottom) / span)) * geo.size.width
                                Circle().fill(.white).frame(width: 7, height: 7).overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1)).offset(x: max(0, min(geo.size.width - 7, now - 3.5)))
                            }
                        }
                    }.frame(height: 5)
                    Text(w.degrees(day.high)).frame(width: 36, alignment: .leading)
                }
                .font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                .frame(height: WeatherModel.dayHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(today ? "Today" : reading.label(day)), \(day.sky.title(day: true)), low \(w.degrees(day.low)), high \(w.degrees(day.high)), \(day.rainChance) percent chance of rain or snow")
            }
        }.padding(.horizontal, Space.m)
    }
}

/// The next 24 hours. Swipe sideways for the later ones.
private struct HourRow: View {
    let reading: WeatherReading
    var body: some View {
        let w = WeatherModel.shared, hours = reading.hoursAhead()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(hours) { hour in
                    let first = hour.id == hours.first?.id
                    VStack(spacing: 3) {
                        Text(first ? "Now" : reading.label(hour)).font(.system(size: 10.5, weight: first ? .bold : .medium)).opacity(first ? 1 : 0.85)
                        Image(systemName: hour.sky.symbol(day: hour.day)).symbolRenderingMode(.multicolor).font(.system(size: 13, weight: .semibold)).frame(height: 16)
                        Text(hour.rainChance >= 10 ? "\(hour.rainChance)%" : " ").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(red: 0.62, green: 0.87, blue: 1)).frame(height: 9)
                        Text(w.degrees(hour.temperature)).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    .lineLimit(1).fixedSize().frame(width: 44)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(first ? "Now" : reading.label(hour)), \(w.degrees(hour.temperature)), \(hour.sky.title(day: hour.day)), \(hour.rainChance) percent chance of rain or snow")
                }
            }
        }
        .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
    }
}

/// The moving sky. Everything's place comes from the time, so nothing is kept between frames,
/// and it only draws while the island is open. Reduce Motion holds it still.
struct SkyView: View {
    let sky: Sky
    let day: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: Motion.reduceMotion)) { ctx in
            Canvas { g, size in
                Self.draw(sky, day: day, at: Motion.reduceMotion ? 1000 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86400), in: &g, size: size)
            }
        }
        .background(LinearGradient(colors: sky.colors(day: day), startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    /// The same number between 0 and 1 for the same thing every time.
    static func chance(_ i: Int, _ salt: Int) -> Double {
        let v = sin(Double(i) * 127.1 + Double(salt) * 311.7) * 43758.5453
        return v - v.rounded(.down)
    }
    static func wrap(_ v: Double) -> Double { v - v.rounded(.down) }

    static func draw(_ sky: Sky, day: Bool, at t: Double, in g: inout GraphicsContext, size: CGSize) {
        if sky == .clear || sky == .partly { day ? sun(t, &g, size) : stars(t, &g, size) }
        switch sky {
        case .clear: break
        case .partly: clouds(4, 0.34, t, &g, size)
        case .cloudy: clouds(8, 0.3, t, &g, size)
        case .fog: fog(t, &g, size)
        case .drizzle: clouds(5, 0.16, t, &g, size); rain(34, 0.7, t, &g, size)
        case .rain: clouds(6, 0.14, t, &g, size); rain(80, 1, t, &g, size)
        case .snow: clouds(5, 0.16, t, &g, size); snow(t, &g, size)
        case .thunder: clouds(7, 0.14, t, &g, size); glow(t, &g, size); rain(80, 1.1, t, &g, size)
        }
    }
    private static func blob(_ g: inout GraphicsContext, _ rect: CGRect, _ color: Color, _ opacity: Double) {
        let center = CGPoint(x: rect.midX, y: rect.midY), squash = rect.height / rect.width
        var c = g
        c.translateBy(x: center.x, y: center.y); c.scaleBy(x: 1, y: squash)
        let r = rect.width / 2
        c.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
               with: .radialGradient(Gradient(colors: [color.opacity(opacity), color.opacity(opacity * 0.6), color.opacity(0)]), center: .zero, startRadius: 0, endRadius: r))
    }
    private static func sun(_ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        let c = CGPoint(x: size.width * 0.66, y: min(62, size.height * 0.45)), warm = Color(red: 1, green: 0.86, blue: 0.5)
        for i in 0..<9 {
            let a = Double(i) / 9 * 2 * .pi + t * 0.05, spread = 0.1, far = size.width * 0.42
            var ray = Path(); ray.move(to: c)
            ray.addLine(to: CGPoint(x: c.x + cos(a - spread) * far, y: c.y + sin(a - spread) * far))
            ray.addLine(to: CGPoint(x: c.x + cos(a + spread) * far, y: c.y + sin(a + spread) * far)); ray.closeSubpath()
            let light = 0.13 + 0.05 * sin(t * 0.6 + Double(i) * 1.7)
            g.fill(ray, with: .radialGradient(Gradient(colors: [warm.opacity(light), warm.opacity(0)]), center: c, startRadius: 4, endRadius: far))
        }
        let r = 46 + 3 * sin(t * 0.8)
        blob(&g, CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), warm, 0.7)
        g.fill(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)), with: .color(Color(red: 1, green: 0.95, blue: 0.78)))
    }
    private static func stars(_ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<46 {
            let r = 0.4 + chance(i, 3) * 0.8, light = 0.25 + 0.6 * (0.5 + 0.5 * sin(t * (0.5 + chance(i, 4)) + chance(i, 5) * 6.28))
            g.fill(Path(ellipseIn: CGRect(x: chance(i, 1) * size.width, y: chance(i, 2) * size.height, width: r * 2, height: r * 2)), with: .color(.white.opacity(light)))
        }
    }
    private static func clouds(_ n: Int, _ opacity: Double, _ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<n {
            let w = 110 + chance(i, 6) * 90, h = w * 0.36, span = size.width + w * 2
            let x = wrap((Double(i) + chance(i, 7) * 0.6) / Double(n) + t * (5 + chance(i, 8) * 6) / span) * span - w
            let y = (chance(i, 9) * 0.75 - 0.2) * size.height
            for (dx, dy, k) in [(0.0, 0.1, 1.0), (-0.2, -0.05, 0.6), (0.18, -0.12, 0.7)] {
                blob(&g, CGRect(x: x + dx * w - w * k / 2, y: y + dy * w - h * k / 2, width: w * k, height: h * k * 1.3), .white, opacity)
            }
        }
    }
    private static func fog(_ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<6 {
            let w = size.width * (0.8 + chance(i, 11) * 0.5), x = size.width / 2 + sin(t * (0.08 + chance(i, 12) * 0.08) + Double(i) * 1.3) * size.width * 0.35
            blob(&g, CGRect(x: x - w / 2, y: size.height * (Double(i) / 6) - 8, width: w, height: 28), .white, 0.2)
        }
    }
    private static func rain(_ n: Int, _ speed: Double, _ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<n {
            let near = 0.45 + chance(i, 13) * 0.55, long = 13 * near * speed, fall = size.height + long * 2
            let y = wrap(chance(i, 14) + t * 170 * near * speed / fall) * fall - long
            let x = chance(i, 15) * (size.width + 20) - y * 0.14
            var drop = Path(); drop.move(to: CGPoint(x: x, y: y)); drop.addLine(to: CGPoint(x: x - long * 0.14, y: y + long))
            g.stroke(drop, with: .color(.white.opacity(0.38 * near)), style: StrokeStyle(lineWidth: 1.1 * near, lineCap: .round))
        }
    }
    private static func snow(_ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<48 {
            let near = 0.4 + chance(i, 16) * 0.6, r = 1.9 * near, fall = size.height + 10
            let y = wrap(chance(i, 17) + t * 15 * near / fall) * fall - 5
            let x = chance(i, 18) * size.width + sin(t * (0.5 + chance(i, 19) * 0.6) + Double(i)) * 7
            g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.8 * near)))
        }
    }
    /// Lightning as a soft glow behind the clouds that swells and fades, never a flash.
    private static func glow(_ t: Double, _ g: inout GraphicsContext, _ size: CGSize) {
        let every = 7.0, n = Int(t / every), p = t / every - Double(n), light = p < 0.22 ? pow(sin(p / 0.22 * .pi), 2) : 0
        guard light > 0 else { return }
        let x = size.width * (0.25 + chance(n, 20) * 0.6)
        blob(&g, CGRect(x: x - 130, y: -70, width: 260, height: 150), Color(red: 0.8, green: 0.84, blue: 1), 0.5 * light)
    }
}

// MARK: - Settings

struct WeatherSection: View {
    @State private var text = ""
    @State private var found: [WeatherCity]?
    @State private var searching = false
    @State private var offline = false
    var body: some View {
        @Bindable var w = WeatherModel.shared
        Section {
            Toggle("Show the weather", isOn: $w.enabled.animation(Motion.pick(Motion.morph)))
            if w.enabled {
                Toggle("Use my current location", isOn: $w.follows.animation(Motion.smooth))
                if w.follows {
                    if Place.shared.denied {
                        LabeledContent("Location is off for Veylit") {
                            Button("Open Settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") { NSWorkspace.shared.open(url) } }
                        }
                    }
                    if let city = w.city { LabeledContent(Place.shared.denied ? "Still showing" : "Showing") { Text(city.full).foregroundStyle(.secondary) } }
                } else if let city = w.city {
                    LabeledContent("City") { Text(city.full).foregroundStyle(.secondary); Button("Remove") { w.choose(nil) } }
                }
                if !w.follows { HStack {
                    TextField(w.city == nil ? "Your city" : "Change city", text: $text, prompt: Text("Type a city")).onSubmit(search)
                    Button("Search", action: search).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || searching)
                } }
                if offline && !w.follows { Text("Couldn't search. Check your internet connection and try again.").font(.caption).foregroundStyle(.secondary) }
                if let found, !w.follows {
                    if found.isEmpty { Text("No city found with that name.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(found) { city in
                        LabeledContent(city.full) { Button("Use") { w.choose(city); withAnimation(Motion.smooth) { self.found = nil; text = "" } } }
                    }
                }
                Picker("Temperature", selection: $w.fahrenheit) { Text("Celsius").tag(false); Text("Fahrenheit").tag(true) }
            }
        } header: { Text("Weather") } footer: {
            Text("The weather comes from [Open-Meteo.com](https://open-meteo.com), which is sent the city you search for, or your approximate position if you use your current location. Apple looks up the name of the place you're in.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func search() {
        let name = text.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !searching else { return }
        searching = true
        Task {
            let result = await WeatherModel.search(name)
            withAnimation(Motion.smooth) { searching = false; offline = result == nil; found = result }
        }
    }
}
