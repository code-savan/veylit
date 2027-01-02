// The weather: reading forecasts, following the Mac, and the room it takes in the island.
// Made-up forecasts and places; nothing goes out and your location is never asked for.

import AppKit
import SwiftUI

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }
func pump(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }

/// Two days and three hours, from the start of this hour.
func forecast(_ temperature: Double, offset: Int = 0) -> Data {
    let hour = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600, day = ((hour + Double(offset)) / 86400).rounded(.down) * 86400 - Double(offset)
    return Data("""
    {"utc_offset_seconds":\(offset),"current":{"temperature_2m":\(temperature),"apparent_temperature":1.0,"weather_code":71,"is_day":1},
     "hourly":{"time":[\(hour),\(hour + 3600),\(hour + 7200)],"temperature_2m":[1.0,null,3.0],"weather_code":[0,1,95],"is_day":[1,1,0],"precipitation_probability":[0,5,80]},
     "daily":{"time":[\(day),\(day + 86400)],"weather_code":[61,3],"temperature_2m_max":[4.6,7],"temperature_2m_min":[-2.4,0],"precipitation_probability_max":[40,null]}}
    """.utf8)
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.accessory)
    for key in ["weather", "weatherFollows", "weatherCity", "weatherReading"] { P.defaults.removeObject(forKey: key) }
    var asked: [[String: String]] = [], temperature = 20.0, online = true
    WeatherModel.testReply = { _, query in asked.append(query); return online ? forecast(temperature) : nil }
    var located = 0, here: WeatherCity?
    Place.test = { located += 1; return here }
    let w = WeatherModel.shared, m = IslandModel.shared
    m.geometry = IslandGeometry(hasNotch: true, notchWidth: 200, barHeight: 32)

    print("Off until asked for")
    m.mode = .expanded; m.tab = .today; let plain = m.targetSize
    w.refresh(); pump(0.2)
    check(!w.enabled && !w.follows && asked.isEmpty && located == 0, "nothing is sent and the location isn't asked for")
    check(w.wing == 0 && w.stripSpace == 0, "and it takes no room")

    print("Reading a forecast")
    let r = WeatherReading.parse(forecast(20, offset: -18000))!
    check(r.temperature == 20 && r.high == 4.6 && r.rainChance == 40 && r.sky == .snow, "now and today")
    check(r.hours.count == 2 && r.hours.last?.sky == .thunder, "an hour with a gap in it is left out")
    check(r.days?.count == 2 && r.days?.last?.rainChance == 0 && r.daysAhead().count == 2, "the days")
    check(r.daysAhead(Date().addingTimeInterval(86400)).count == 1, "yesterday drops off")
    check(WeatherReading.parse(Data("{}".utf8)) == nil, "a broken reply is no forecast")
    check(WeatherModel.degrees(-0.4, fahrenheit: false) == "0°" && WeatherModel.degrees(20, fahrenheit: true) == "68°", "degrees")
    check(WeatherModel.cities(Data(#"{"results":[{"name":"Lagos","latitude":6.45,"longitude":3.39,"admin1":"Lagos State","country":"Nigeria"}]}"#.utf8))?.first?.full == "Lagos, Lagos State, Nigeria"
        && WeatherModel.cities(Data("{}".utf8)) == [] && WeatherModel.cities(Data("?".utf8)) == nil, "a city search: found, none, failed")

    print("A chosen city")
    let lagos = WeatherCity(name: "Lagos", region: "Nigeria", latitude: 6.4541, longitude: 3.3947)
    w.enabled = true; w.choose(lagos); pump(0.9)
    check(w.current?.temperature == 20 && asked.last?["latitude"] == "6.45" && located == 0, "gets its forecast without asking where you are")
    check(m.targetSize.height == plain.height + w.stripSpace && w.stripSpace > 0, "Today grows by the strip")
    m.tab = .media; check(w.stripSpace == 0, "the other tabs don't"); m.tab = .today
    // Daytime sky behind the strip, where there'd otherwise be black.
    let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = NSHostingView(rootView: IslandRoot())
    @MainActor func blue() -> CGFloat {
        pump(1); let v = win.contentView!, b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: b)
        return b.colorAt(x: b.pixelsWide / 2, y: Int(Double(b.pixelsHigh) * 115 / 400))?.usingColorSpace(.sRGB)?.blueComponent ?? 0
    }
    m.mode = .expanded; let sky = blue(); w.enabled = false; let black = blue(); w.enabled = true; pump(0.2)
    check(sky > 0.3 && black < 0.15, "and the sky is drawn there")
    w.toggleWeek(); check(w.showsWeek && m.expandedContentHeight == 0, "a click shows the week")
    m.select(.media); check(!w.weekOpen, "choosing a tab closes it"); m.tab = .today
    m.mode = .compact; let wide = m.targetSize.width; w.enabled = false; let narrow = m.targetSize.width; w.enabled = true; pump(0.2)
    check(wide == narrow + WeatherModel.wing * 2, "the closed island makes room at both ends")
    online = false; w.refresh(); pump(0.2)
    check(w.failed && w.current?.temperature == 20, "offline, the last forecast stays")

    print("Following the Mac")
    let rough = Place.rough(-33.8688, 151.2093); check(rough.0 == -33.9 && rough.1 == 151.2, "the position is rounded")
    let sydney = WeatherCity(name: "Sydney", region: "Australia", latitude: rough.0, longitude: rough.1)
    here = sydney; w.follows = true; pump(0.2)
    check(w.city == lagos && w.current?.temperature == 20, "without the new forecast, the old place and its weather stay together")
    online = true; temperature = 30; w.refresh(); pump(0.2)
    check(w.city == sydney && w.current?.temperature == 30, "then both change at once")
    here = nil; temperature = 31; w.refresh(); pump(0.2)
    check(w.city == sydney && w.current?.temperature == 31, "if the location can't be found, the last place is used")
    w.choose(lagos); pump(0.2); let before = located; w.refresh(); pump(0.2)
    check(!w.follows && w.city == lagos && located == before, "choosing a city stops asking where you are")
    w.choose(nil); pump(0.2); check(!w.inIsland && w.reading == nil, "removing it clears everything")
    for key in ["weather", "weatherFollows", "weatherCity", "weatherReading"] { P.defaults.removeObject(forKey: key) }
}
print(failures == 0 ? "All weather checks passed" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
