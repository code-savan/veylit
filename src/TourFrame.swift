// One moment of a tour scene. Nothing here keeps state: the time goes in, the picture comes out.

import AppKit
import SwiftUI

struct TourFrame: View {
    let scene: TourScene, t: Double
    static let size = CGSize(width: 512, height: 270), screen = CGSize(width: 512, height: 236)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                TourWallpaper(second: scene == .desktops ? go(5.3, 0.6) : 0)
                menuBar
                picture
            }
            .frame(width: Self.screen.width, height: Self.screen.height).clipped()
            caption
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(white: 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Time

    /// 0 to 1, starting and ending gently. For things a hand moves.
    private func go(_ start: Double, _ seconds: Double = 0.5) -> CGFloat {
        let x = min(1, max(0, (t - start) / seconds))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
    /// 0 to 1 on the island's own spring.
    private func pop(_ start: Double, _ response: Double = 0.36) -> CGFloat {
        guard t > start else { return 0 }
        let z = 0.82, w = 2 * Double.pi / response, d = w * (1 - z * z).squareRoot(), x = t - start
        return 1 - exp(-z * w * x) * (cos(d * x) + z * w / d * sin(d * x))
    }
    /// Visible between two moments, with a short fade at each end.
    private func seen(_ from: Double, _ to: Double = .infinity, fade: Double = 0.18) -> Double {
        min(1, max(0, (t - from) / fade)) * min(1, max(0, (to - t) / fade))
    }
    /// Springs from one size to the next as time passes.
    private func value(_ keys: [(Double, CGFloat)]) -> CGFloat {
        var v = keys[0].1
        for i in 1..<max(1, keys.count) { v += (keys[i].1 - keys[i - 1].1) * pop(keys[i].0) }
        return v
    }
    /// Where the pointer is: each entry is when it sets off, when it arrives, and where.
    private func path(_ from: CGPoint, _ moves: [(Double, Double, CGPoint)]) -> CGPoint {
        var p = from
        for m in moves {
            let k = go(m.0, m.1 - m.0)
            p = CGPoint(x: p.x + (m.2.x - p.x) * k, y: p.y + (m.2.y - p.y) * k)
        }
        return p
    }
    private func typed(_ text: String, _ from: Double, _ to: Double) -> String {
        String(text.prefix(Int(Double(text.count) * min(1, max(0, (t - from) / (to - from))))))
    }

    // MARK: The line under the screen

    private var caption: some View {
        let steps = scene.steps, i = steps.lastIndex { $0.at <= t } ?? 0
        return HStack(spacing: 8) {
            Text("\(i + 1)").font(.system(size: 10.5, weight: .bold, design: .rounded)).foregroundStyle(.black).frame(width: 17, height: 17).background(Circle().fill(Ink.focus))
            Text(steps[i].text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .opacity(i == 0 ? 1 : seen(steps[i].at, fade: 0.2))
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 12)
    }

    private var menuBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "apple.logo"); Text("Finder").fontWeight(.bold); Text("File"); Text("Edit"); Text("View")
            Spacer()
            Image(systemName: "wifi"); Text("9:41")
        }
        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 12)
        .frame(width: Self.screen.width, height: 19).background(.black.opacity(0.16)).position(x: 256, y: 9.5)
    }

    @ViewBuilder private var picture: some View {
        switch scene {
        case .music: music
        case .send: send
        case .shelf: shelf
        case .copies: copies
        case .note: note
        case .undo: undo
        case .focus: focus
        case .meeting: meeting
        case .desktops: desktops
        case .devices: devices
        case .privacy: privacy
        case .light: light
        case .login: login
        }
    }

    // MARK: - The notch

    private static let wide: CGFloat = 356, closed: CGFloat = 112

    /// The island at one size, with whatever is in it. The top edge flares like the real one.
    private func island<V: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ inside: () -> V) -> some View {
        let open = min(1, max(0, (h - 20) / 60)), shape = IslandShape(flare: 5, radius: 9 + 13 * open)
        return ZStack(alignment: .top) { Color.black; inside() }
            .frame(width: max(40, w) + 10, height: max(18, h), alignment: .top).clipShape(shape)
            .shadow(color: .black.opacity(0.45 * open), radius: 14, y: 6)
            .position(x: 256, y: max(18, h) / 2)
    }

    private static let tabs: [(symbol: String, name: String)] = [("play.fill", "Now Playing"), ("calendar", "Today"), ("timer", "Focus"), ("square.grid.2x2.fill", "Desktops"), ("tray.fill", "Shelf"), ("paperplane.fill", "Drop"), ("arrow.uturn.backward", "Undo")]

    /// The row of tabs along the top, with one of them open.
    private func card<V: View>(_ tab: Int, battery: Bool = false, @ViewBuilder _ inside: () -> V) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                HStack(spacing: 1) {
                    ForEach(Self.tabs.indices, id: \.self) { i in
                        HStack(spacing: 4) {
                            Image(systemName: Self.tabs[i].symbol).font(.system(size: 8.5, weight: .semibold))
                            if i == tab { Text(Self.tabs[i].name).font(.system(size: 9, weight: .semibold)).fixedSize() }
                        }
                        .foregroundStyle(i == tab ? Ink.primary : Ink.secondary)
                        .padding(.horizontal, i == tab ? 7 : 4.5).frame(height: 17)
                        .background(Capsule().fill(i == tab ? Ink.selected : .clear))
                    }
                }
                .background(Capsule().fill(Ink.well))
                Spacer(minLength: 0)
                HStack(spacing: 3) { Text("53%").fixedSize().font(.system(size: 8.5, weight: .semibold)); Image(systemName: "battery.50percent").font(.system(size: 9)) }
                    .padding(.horizontal, 6).frame(height: 17).background(Capsule().fill(battery ? Ink.selected : Ink.well))
                ForEach(["square.and.pencil", "pin.fill", "questionmark", "gearshape.fill"], id: \.self) { Image(systemName: $0).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Ink.secondary) }
            }
            .padding(.top, 5)
            inside().frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 14).frame(width: Self.wide)
    }

    private func well<V: View>(height: CGFloat = 32, @ViewBuilder _ inside: () -> V) -> some View {
        HStack(spacing: 9) { inside() }.padding(.horizontal, 10).frame(height: height)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.well))
    }
    private func two(_ a: String, _ b: String, size: CGFloat = 11) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(a).font(.system(size: size, weight: .semibold)); Text(b).font(.system(size: size - 1.5)).foregroundStyle(Ink.secondary)
        }.lineLimit(1)
    }
    private func chip(_ text: String, _ fill: Color = Ink.fillHover, _ ink: Color = .white, size: CGFloat = 9.5, down: Bool = false) -> some View {
        Text(text).font(.system(size: size, weight: .semibold)).foregroundStyle(ink).fixedSize()
            .padding(.horizontal, 10).frame(height: 21).background(Capsule().fill(fill)).scaleEffect(down ? 0.93 : 1)
    }

    /// The two halves that appear when a file is held over the notch.
    private func targets(shelf: Bool, drop: Bool) -> some View {
        HStack(spacing: 8) {
            target("tray.and.arrow.down.fill", "Shelf", "Keep it handy", .white, 0.08, shelf)
            target("paperplane.fill", "Drop", "Send to a PC or phone", Ink.drop, 0.14, drop)
        }
        .padding(EdgeInsets(top: 24, leading: 12, bottom: 11, trailing: 12)).frame(width: Self.wide, height: 118)
    }
    private func target(_ symbol: String, _ title: String, _ detail: String, _ tint: Color, _ fill: Double, _ on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? tint : Ink.secondary)
            Text(title).font(.system(size: 11.5, weight: .semibold)); Text(detail).font(.system(size: 9.5)).foregroundStyle(Ink.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(on ? tint.opacity(fill) : .white.opacity(0.025)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(on ? tint.opacity(0.7) : .white.opacity(0.16), style: StrokeStyle(lineWidth: on ? 1.5 : 1, dash: on ? [] : [4, 3])))
        .scaleEffect(on ? 1 : 0.97)
    }

    /// What the notch shows while it's closed.
    private func slim(_ symbol: String, _ text: String, _ tint: Color, ring: Double? = nil) -> some View {
        HStack {
            if let ring { ProgressRing(progress: ring, tint: tint, lineWidth: 2).frame(width: 11, height: 11) }
            else { Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(tint) }
            Spacer()
            Text(text).font(.system(size: 9.5, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tint).fixedSize()
        }
        .padding(.horizontal, 11)
    }

    // MARK: - The desktop

    /// A light app window.
    private func window<V: View>(_ title: String, _ w: CGFloat, _ h: CGFloat, @ViewBuilder _ inside: () -> V) -> some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 4) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 6.5, height: 6.5) }
                    Spacer()
                }.padding(.horizontal, 8)
                Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.black.opacity(0.7))
            }
            .frame(height: 19).background(Color(white: 0.93))
            inside().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).foregroundStyle(.black.opacity(0.85)).background(.white)
        }
        .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
        .compositingGroup().shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }

    /// The white page Finder draws for a file.
    private func page(_ symbol: String, _ size: CGFloat = 34) -> some View {
        ZStack(alignment: .topTrailing) {
            Path { p in
                let w = size * 0.78, h = size, f = size * 0.24
                p.move(to: .zero); p.addLine(to: CGPoint(x: w - f, y: 0)); p.addLine(to: CGPoint(x: w, y: f)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath()
            }.fill(Color(white: 0.96)).shadow(color: .black.opacity(0.3), radius: 1.2, y: 0.6)
            Path { p in let f = size * 0.24; p.move(to: .zero); p.addLine(to: CGPoint(x: f, y: f)); p.addLine(to: CGPoint(x: 0, y: f)); p.closeSubpath() }.fill(Color(white: 0.78)).frame(width: size * 0.24, height: size * 0.24)
            Image(systemName: symbol).font(.system(size: size * 0.36)).foregroundStyle(Color(red: 0.27, green: 0.5, blue: 0.86)).frame(width: size * 0.78, height: size).offset(y: size * 0.08)
        }
        .frame(width: size * 0.78, height: size)
    }

    private static let beach = CGPoint(x: 50, y: 156)
    private func finder(held: Bool) -> some View {
        window("Downloads", 212, 116) {
            HStack(alignment: .top, spacing: 0) {
                ForEach([("photo", "Beach.jpg"), ("doc.text", "Invoice.pdf"), ("film", "Trip.mov")], id: \.1) { f in
                    let on = held && f.1 == "Beach.jpg"
                    VStack(spacing: 5) {
                        Group { if f.0 == "photo" { print(40) } else { page(f.0) } }.frame(height: 34).padding(5).background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(on ? 0.1 : 0)))
                        Text(f.1).font(.system(size: 8.5, weight: .medium)).foregroundStyle(on ? .white : .black.opacity(0.8)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(on ? Color.blue : .clear))
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.top, 14).padding(.horizontal, 4)
        }
    }

    /// The file under the pointer while it's being dragged.
    private func ghost(_ at: CGPoint, _ from: Double, _ to: Double) -> some View {
        VStack(spacing: 3) {
            print(40)
            Text("Beach.jpg").font(.system(size: 8, weight: .medium)).padding(.horizontal, 4).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 3).fill(.blue))
        }
        .scaleEffect(1 - 0.45 * go(to - 0.02, 0.2)).opacity(0.9 * seen(from, to + 0.16, fade: 0.12)).position(x: at.x, y: at.y + 4)
    }

    private func pointer(_ at: CGPoint, clicks: [Double] = [], holds: [(Double, Double)] = []) -> some View {
        let down = clicks.contains { t >= $0 - 0.08 && t < $0 + 0.12 } || holds.contains { t >= $0.0 && t < $0.1 }
        return ZStack(alignment: .topLeading) {
            ForEach(clicks, id: \.self) { c in
                let k = min(1, max(0, (t - c) / 0.4))
                Circle().stroke(.white.opacity(k > 0 && k < 1 ? 0.9 * (1 - k) : 0), lineWidth: 1.5).frame(width: 8 + 20 * k, height: 8 + 20 * k).frame(width: 30, height: 30).offset(x: -15, y: -15)
            }
            Image(nsImage: Self.arrow).resizable().frame(width: Self.arrow.size.width * 1.08, height: Self.arrow.size.height * 1.08)
                .offset(x: -Self.tip.x * 1.08, y: -Self.tip.y * 1.08).scaleEffect(down ? 0.88 : 1, anchor: .topLeading)
        }
        .frame(width: 0, height: 0, alignment: .topLeading).position(at)
    }
    private static let arrow = NSCursor.arrow.image, tip = NSCursor.arrow.hotSpot

    /// Keys at the bottom of the screen, pressed one after another.
    private func keys(_ caps: [String], _ at: Double, x: CGFloat = 256, y: CGFloat = 208) -> some View {
        HStack(spacing: 5) {
            ForEach(caps.indices, id: \.self) { i in
                let down = t > at + Double(i) * 0.09 && t < at + 0.75
                Text(caps[i]).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 8).frame(minWidth: 28).frame(height: 27)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(down ? Ink.focus : Color(white: 0.97)))
                    .shadow(color: .black.opacity(0.4), radius: down ? 1 : 3, y: down ? 0.5 : 2.5).offset(y: down ? 2 : 0)
            }
        }
        .padding(7).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.45)))
        .opacity(seen(at - 0.45, at + 1.2)).position(x: x, y: y)
    }

    /// A photo: a different corner of the desktop picture each time, so it's a real one.
    private func photo(_ radius: CGFloat = 6, _ corner: UnitPoint = .bottomLeading, zoom: CGFloat = 2.1) -> some View {
        TourWallpaper().scaleEffect(zoom, anchor: corner).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    /// How Finder shows a picture: the picture itself, with a thin white edge.
    private func print(_ w: CGFloat) -> some View {
        photo(1).padding(w * 0.05).background(.white).frame(width: w, height: w * 0.76).compositingGroup().shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.8)
    }
    private func lines(_ widths: [CGFloat], _ gray: Double = 0.82) -> some View {
        VStack(alignment: .leading, spacing: 7) { ForEach(widths.indices, id: \.self) { Capsule().fill(Color(white: gray)).frame(width: widths[$0], height: 4) } }
    }

    // MARK: - Scenes

    @ViewBuilder private var music: some View {
        let next = t > 4.2, open = seen(1.6, 6.45, fade: 0.14)
        let at = path(CGPoint(x: 352, y: 176), [(0.4, 1.45, CGPoint(x: 262, y: 10)), (3.1, 3.9, CGPoint(x: 289, y: 100)), (5.7, 6.6, CGPoint(x: 372, y: 190))])
        let w = value([(0, 156), (1.45, Self.wide), (6.4, 156)]), h = value([(0, 20), (1.45, 124), (6.4, 20)])
        island(w, h) {
            HStack { art(next).frame(width: 13, height: 13); Spacer(); bars }.padding(.horizontal, 11).frame(width: 156, height: 20).opacity(1 - open)
            card(0) {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        art(next).frame(width: 38, height: 38)
                        two(next ? "Night Drive" : "Golden Hour", next ? "June Harbor · City Lights" : "June Harbor · Long Weekend", size: 12)
                        Spacer(); bars
                    }
                    HStack(spacing: 7) {
                        let s = next ? Int(t - 4.2) : 84 + Int(t)
                        Text(String(format: "%d:%02d", s / 60, s % 60))
                        Capsule().fill(.white.opacity(0.2)).frame(height: 3.5).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: next ? 4 + (t - 4.2) : 94 + t, height: 3.5) }
                        Text(next ? "−3:21" : "−2:06")
                    }.font(.system(size: 8.5)).monospacedDigit().foregroundStyle(Ink.secondary)
                    ZStack {
                        HStack(spacing: 5) { Image(systemName: "speaker.wave.2.fill").font(.system(size: 8.5)); Capsule().fill(.white.opacity(0.9)).frame(width: 40, height: 3); Spacer(); Image(systemName: "laptopcomputer").font(.system(size: 9)) }.foregroundStyle(Ink.secondary)
                        HStack(spacing: 22) {
                            Image(systemName: "backward.fill"); Image(systemName: "pause.fill").font(.system(size: 17))
                            Image(systemName: "forward.fill").scaleEffect(abs(t - 4.2) < 0.12 ? 0.82 : 1)
                        }.font(.system(size: 13))
                    }
                }
            }.frame(height: 124).opacity(open)
        }
        pointer(at, clicks: [4.2])
    }
    private func art(_ next: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LinearGradient(colors: next ? [Color(red: 0.2, green: 0.2, blue: 0.6), Color(red: 0.9, green: 0.3, blue: 0.6)] : [.orange, Color(red: 0.95, green: 0.35, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(GeometryReader { g in Circle().fill(.white.opacity(0.85)).frame(width: g.size.width * 0.34).position(x: g.size.width * 0.62, y: g.size.height * 0.42) })
    }
    private var bars: some View {
        HStack(alignment: .center, spacing: 1.8) { ForEach(0..<5) { i in Capsule().fill(.orange).frame(width: 2, height: 4 + 7 * abs(sin(t * (3.1 + Double(i) * 0.7) + Double(i)))) } }.frame(height: 12)
    }

    /// Both start the same way: a file is picked up in Finder and carried to the notch.
    private func carry(to half: CGPoint) -> [(Double, Double, CGPoint)] {
        [(0.25, 0.95, CGPoint(x: Self.beach.x + 4, y: Self.beach.y + 6)), (1.25, 2.15, CGPoint(x: 250, y: 24)), (2.4, 3.0, half)]
    }

    @ViewBuilder private var shelf: some View {
        let at = path(CGPoint(x: 170, y: 214), carry(to: CGPoint(x: 222, y: 90)) + [(4.0, 4.6, CGPoint(x: 330, y: 196)), (5.9, 6.6, CGPoint(x: 262, y: 10)), (6.8, 7.3, CGPoint(x: 128, y: 62)), (7.6, 8.6, CGPoint(x: 372, y: 190))])
        let w = value([(0, Self.closed), (2.0, Self.wide), (4.4, 150), (6.55, Self.wide), (8.3, Self.closed)])
        let h = value([(0, 20), (2.0, 118), (3.4, 122), (4.4, 20), (6.55, 122), (8.3, 20)])
        finder(held: t > 1.0).position(x: 124, y: 166).opacity(1 - go(4.7, 0.35))
        window("New Message", 214, 106) {
            VStack(alignment: .leading, spacing: 6) {
                Text("To:  Ada").font(.system(size: 9)); Divider().overlay(.black.opacity(0.1))
                Text("Here's the one from Sunday.").font(.system(size: 9))
                HStack(spacing: 5) { print(26); Text("Beach.jpg").font(.system(size: 8.5, weight: .medium)); Text("8.4 MB").font(.system(size: 8)).foregroundStyle(.black.opacity(0.5)) }
                    .padding(5).background(RoundedRectangle(cornerRadius: 6).fill(.blue.opacity(0.12))).opacity(seen(8.85)).scaleEffect(0.92 + 0.08 * pop(8.85), anchor: .leading)
            }.padding(9)
        }.position(x: 378, y: 172).opacity(go(4.8, 0.35))
        island(w, h) {
            targets(shelf: t > 2.75, drop: false).opacity(seen(2.1, 3.45))
            slim("tray.fill", "1", .white).frame(width: 150, height: 20).opacity(seen(4.55, 6.55))
            card(4) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        VStack(spacing: 6) { print(34); Text("Beach.jpg").font(.system(size: 8.5, weight: .medium)).foregroundStyle(Ink.secondary) }
                            .frame(width: 62, height: 56).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.well))
                            .scaleEffect(0.9 + 0.1 * pop(3.5)).opacity(t > 7.7 ? 0.4 : 1)
                        Spacer()
                    }
                    HStack { Text("1 item · drag it out to use it").font(.system(size: 9)).foregroundStyle(Ink.tertiary); Spacer(); chip("AirDrop", size: 9); chip("Clear", size: 9) }
                }
            }.frame(height: 122).opacity(max(seen(3.5, 4.5), seen(6.7, 8.35)))
        }
        ghost(at, 1.2, 3.4); ghost(at, 7.6, 8.8)
        pointer(at, holds: [(1.05, 3.4), (7.45, 8.8)])
    }

    @ViewBuilder private var send: some View {
        let pc = CGPoint(x: 128, y: 98), at = path(CGPoint(x: 170, y: 214), carry(to: CGPoint(x: 394, y: 90)) + [(3.9, 4.6, pc), (5.2, 5.9, CGPoint(x: 250, y: 200)), (8.4, 8.9, CGPoint(x: 262, y: 10)), (9.1, 9.5, CGPoint(x: 198, y: 98)), (9.9, 10.4, CGPoint(x: 330, y: 206))])
        let done = min(1, max(0, (t - 6.6) / 1.2))
        let w = value([(0, Self.closed), (2.0, Self.wide), (5.6, 160), (8.8, Self.wide), (12.2, Self.closed)])
        let h = value([(0, 20), (2.0, 118), (3.4, 136), (5.6, 20), (8.8, 136), (12.2, 20)])
        finder(held: t > 1.0).position(x: 124, y: 166).opacity(1 - go(5.0, 0.35))
        // The PC. Windows asks once, with its own message.
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.12))
            LinearGradient(colors: [Color(red: 0.05, green: 0.27, blue: 0.62), Color(red: 0.2, green: 0.6, blue: 0.95)], startPoint: .bottomLeading, endPoint: .topTrailing).padding(5)
            Image(systemName: "square.grid.2x2.fill").font(.system(size: 20)).opacity(0.9).offset(y: -26)
            VStack(alignment: .leading, spacing: 5) {
                Text(done >= 1 ? "Beach.jpg is saved" : "Your Mac is sharing 1 file").font(.system(size: 9.5, weight: .semibold))
                if done >= 1 { Label("In Downloads", systemImage: "checkmark.circle.fill").font(.system(size: 9)).foregroundStyle(Ink.focus) }
                else if t > 6.5 { Capsule().fill(.white.opacity(0.2)).frame(width: 130, height: 4).overlay(alignment: .leading) { Capsule().fill(Ink.drop).frame(width: 130 * done, height: 4) }.padding(.vertical, 6) }
                else { HStack(spacing: 6) { chip("Save", Ink.drop, size: 9, down: abs(t - 6.4) < 0.12); chip("Decline", size: 9) } }
            }
            .frame(width: 140, height: 38, alignment: .leading).padding(7).background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.14)))
            .offset(y: 24).opacity(seen(5.6)).offset(x: 20 * (1 - go(5.6, 0.3)))
        }
        .frame(width: 176, height: 122).overlay(alignment: .bottom) { Capsule().fill(Color(white: 0.55)).frame(width: 204, height: 5).offset(y: 5) }
        .position(x: 388, y: 160).opacity(go(4.7, 0.35) * (1 - go(8.4, 0.3)))
        // The phone, looking at the code in the notch.
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(white: 0.08)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1))
            if t < 11.2 {
                TourCode().frame(width: 34, height: 34).padding(5).background(RoundedRectangle(cornerRadius: 4).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.focus, lineWidth: 2).padding(-5))
            } else {
                VStack(spacing: 6) { photo(5).frame(width: 46, height: 46); Label("Received", systemImage: "checkmark.circle.fill").font(.system(size: 8, weight: .semibold)).foregroundStyle(Ink.focus) }.opacity(seen(11.2))
            }
        }
        .frame(width: 66, height: 104).opacity(seen(9.8)).position(x: 256, y: 186 + 90 * (1 - go(9.9, 0.45)))
        island(w, h) {
            targets(shelf: false, drop: t > 2.75).opacity(seen(2.1, 3.45))
            slim("paperplane.fill", t > 7.8 ? "Sent" : "\(Int(done * 100))%", Ink.drop, ring: t > 7.8 ? nil : done).frame(width: 160, height: 20).opacity(seen(5.8, 8.8))
            card(5) {
                if t > 9.75 {
                    HStack(spacing: 14) {
                        TourCode().frame(width: 62, height: 62).padding(6).background(RoundedRectangle(cornerRadius: 8).fill(.white))
                        two("Scan with the phone's camera", "Quick Share opens by itself", size: 12); Spacer()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 9) { print(30); two("Beach.jpg", "8.4 MB", size: 10.5); Spacer() }
                        Text("Send to").font(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.secondary)
                        HStack(spacing: 0) {
                            place("laptopcomputer", "OFFICE-PC", t > 4.9 && t < 8 ? "Waiting" : "Wi-Fi", down: abs(t - 4.9) < 0.12, wifi: true)
                            place("smartphone", "Android phone", "Scan to send", down: abs(t - 9.65) < 0.12)
                            place("qrcode", "Link", "Any browser"); Spacer()
                        }
                    }
                }
            }.frame(height: 136).opacity(max(seen(3.5, 5.65), seen(8.95, 12.25)))
        }
        ghost(at, 1.2, 3.4)
        pointer(at, clicks: [4.9, 9.65], holds: [(1.05, 3.4)])
    }
    private func place(_ symbol: String, _ name: String, _ detail: String, down: Bool = false, wifi: Bool = false) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 30, height: 30).background(Circle().fill(down ? Ink.selected : Ink.fill))
                .overlay(alignment: .bottomTrailing) { if wifi { Image(systemName: "wifi").font(.system(size: 5.5, weight: .bold)).foregroundStyle(.black).frame(width: 11, height: 11).background(Circle().fill(Ink.drop)) } }
                .scaleEffect(down ? 0.92 : 1)
            Text(name).font(.system(size: 8.5, weight: .semibold)).fixedSize()
            Text(detail).font(.system(size: 7.5)).foregroundStyle(wifi ? Ink.drop : Ink.tertiary).fixedSize()
        }.frame(width: 72)
    }

    @ViewBuilder private var copies: some View {
        let mark = go(0.5, 0.6)
        let at = path(CGPoint(x: 60, y: 200), [(0.0, 0.45, CGPoint(x: 38, y: 80)), (0.5, 1.1, CGPoint(x: 150, y: 80)), (2.3, 2.85, CGPoint(x: 392, y: 104)), (3.2, 3.8, CGPoint(x: 470, y: 214))])
        window("Trip notes", 214, 150) {
            VStack(alignment: .leading, spacing: 9) {
                Text("12 Palm Street, 2nd floor").font(.system(size: 10, weight: .medium)).background(alignment: .leading) { Color.blue.opacity(0.28).frame(width: 124 * mark).padding(.vertical, -2) }
                lines([150, 170, 120, 160, 90])
            }.padding(12)
        }.position(x: 128, y: 118)
        window("Message to Ada", 200, 150) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 1) { Text("Look what I found").font(.system(size: 10)); Rectangle().fill(.blue).frame(width: 1.2, height: 12).opacity(t > 2.9 && Int(t * 2) % 2 == 0 ? 1 : 0) }
                photo().frame(width: 112, height: 72).opacity(seen(7.4)).scaleEffect(0.94 + 0.06 * pop(7.4), anchor: .topLeading)
            }.padding(12)
        }.position(x: 396, y: 118)
        board.scaleEffect(0.96 + 0.04 * pop(3.95)).opacity(seen(3.95, 7.35, fade: 0.14)).position(x: 256, y: 107)
        keys(["⌘", "C"], 1.6, x: 128, y: 172)
        keys(Keys.combo(4).caps, 3.6, y: 216)
        keys(["↓"], 5.3, y: 216).opacity(t < 6.6 ? 1 : 0)
        keys(["return"], 7.0, y: 216)
        pointer(at, clicks: [2.9], holds: [(0.5, 1.15)]).opacity(1 - go(3.9, 0.2))
    }
    /// The clipboard window: its own dark glass, in the middle of the screen, never in the notch.
    private var board: some View {
        let pick = t < 5.35 ? 0 : t < 5.8 ? 1 : 2
        let rows: [(String, String, String)] = [("text.alignleft", "12 Palm Street, 2nd floor", "Notes · now"), ("link", "tryveylit.com", "Safari · 25m"), ("photo", "Picture", "Photos · 8:14 AM"), ("text.alignleft", "Two tickets, row F", "Mail · 7:52 AM")]
        return VStack(spacing: 0) {
            HStack(spacing: 7) { Image(systemName: "magnifyingglass").font(.system(size: 10)); Text("Search everything you copied").font(.system(size: 11)).opacity(0.65); Spacer(); Image(systemName: "ellipsis").font(.system(size: 9)) }.padding(.horizontal, 12).frame(height: 27)
            HStack(spacing: 9) {
                Text("All").foregroundStyle(.black).padding(.horizontal, 7).frame(height: 15).background(Capsule().fill(.white))
                ForEach(["Text", "Links", "Images", "Files", "Colours", "Pinned"], id: \.self) { Text($0).foregroundStyle(.white.opacity(0.75)) }
                Spacer()
            }.font(.system(size: 8.5, weight: .semibold)).padding(.horizontal, 10).padding(.bottom, 7)
            Rectangle().fill(.white.opacity(0.12)).frame(height: 0.7)
            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    ForEach(rows.indices, id: \.self) { i in
                        HStack(spacing: 7) {
                            Group { if i == 2 { photo(4) } else { Image(systemName: rows[i].0).font(.system(size: 8.5)).frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.1))) } }.frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 0) { Text(rows[i].1).font(.system(size: 9, weight: .semibold)); Text(rows[i].2).font(.system(size: 7.5)).opacity(0.55) }
                            Spacer(minLength: 0); Text("⌘\(i + 1)").font(.system(size: 7.5)).opacity(0.45)
                        }.lineLimit(1).padding(.horizontal, 7).frame(height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(pick == i ? 0.16 : 0)))
                    }
                }.padding(6).frame(width: 184)
                Rectangle().fill(.white.opacity(0.12)).frame(width: 0.7)
                Group {
                    if pick == 2 { photo(8).frame(width: 124, height: 84) }
                    else { Text(rows[pick].1).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 344, height: 172).background(Color(white: 0.055).opacity(0.94))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.8))
        .compositingGroup().shadow(color: .black.opacity(0.5), radius: 20, y: 10)
    }

    private var site: some View {
        window("Weekend plans", 300, 176) {
            VStack(alignment: .leading, spacing: 9) { photo(5, .topTrailing, zoom: 1.4).frame(width: 276, height: 62); lines([240, 262, 200, 250, 130]) }.padding(12)
        }
    }
    private var paper: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) { Image(systemName: "sidebar.left"); Spacer(); Text("B").fontWeight(.bold); Text("I").italic(); Image(systemName: "photo"); Image(systemName: "square.and.pencil"); Image(systemName: "ellipsis"); Image(systemName: "xmark") }.font(.system(size: 9.5, weight: .medium)).opacity(0.85)
            Group { if t < 1.9, scene == .note { Text("Title").opacity(0.4) } else { Text(scene == .note ? typed("Ideas for Sunday", 1.9, 2.9) : "Gift for Ada") } }.font(.system(size: 14, weight: .bold)).frame(height: 17)
            Text(scene == .note ? typed("Call the venue\nBook two taxis\nAsk Ada about the cake", 3.1, 5.2) : "The blue scarf\nIt's a surprise").font(.system(size: 10.5)).lineSpacing(3).opacity(0.9)
            Spacer(minLength: 0)
        }
        .padding(12).frame(width: 206, height: 150, alignment: .topLeading).background(Color(red: 0.13, green: 0.16, blue: 0.21).opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.8)).compositingGroup().shadow(color: .black.opacity(0.45), radius: 16, y: 8)
    }

    @ViewBuilder private var note: some View {
        site.position(x: 180, y: 130)
        island(Self.closed, 20) { EmptyView() }
        paper.opacity(seen(1.15, 6.35, fade: 0.16)).position(x: 392, y: 108)
        keys(Keys.combo(2).caps, 0.75); keys(["esc"], 6.0)
    }

    @ViewBuilder private var undo: some View {
        let gone = t > 1.35 && t < 2.85, back = pop(2.85)
        let at = path(CGPoint(x: 420, y: 200), [(4.5, 5.3, CGPoint(x: 262, y: 10)), (7.6, 8.3, CGPoint(x: 420, y: 200))])
        window("Photos", 236, 140) {
            VStack(spacing: 5) { ForEach(0..<2) { j in HStack(spacing: 5) { ForEach(0..<3) { i in photo(3, UnitPoint(x: CGFloat(i) / 2, y: CGFloat(j)), zoom: i == j ? 1.5 : 2.4) } } } }.padding(8)
        }
        .scaleEffect(t < 2.85 ? 1 - 0.05 * go(1.3, 0.2) : 0.95 + 0.05 * back).opacity(gone ? 1 - seen(1.35, fade: 0.15) : t < 2 ? 1 : seen(2.85, fade: 0.15)).position(x: 256, y: 118)
        keys(["⌘", "Q"], 1.0); keys(Keys.combo(5).caps, 2.6)
        island(value([(0, Self.closed), (5.25, Self.wide), (8.0, Self.closed)]), value([(0, 20), (5.25, 130), (8.0, 20)])) {
            card(6) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) { tile("map.fill", .green, "Maps", "Quit", "3m"); tile("doc.fill", .blue, "Invoice.pdf", "Moved", "9m"); tile("music.note", .pink, "Music", "Quit", "20m"); Spacer() }
                    HStack { Text("Click anything to bring it back").font(.system(size: 9)).foregroundStyle(Ink.tertiary); Spacer(); chip("Undo Last  \(Keys.text(5))", size: 9) }
                }
            }.frame(height: 130).opacity(seen(5.4, 8.05))
        }
        pointer(at).opacity(go(4.2, 0.2))
    }
    private func tile(_ symbol: String, _ tint: Color, _ name: String, _ what: String, _ ago: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 23, height: 23).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.gradient))
            Text(name).font(.system(size: 8.5, weight: .semibold))
            HStack { Text(what); Spacer(); Text(ago) }.font(.system(size: 7.5)).foregroundStyle(Ink.tertiary)
        }.padding(.horizontal, 7).frame(width: 76, height: 62).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.well))
    }

    @ViewBuilder private var focus: some View {
        let at = path(CGPoint(x: 360, y: 190), [(0.3, 1.05, CGPoint(x: 262, y: 10)), (1.7, 2.3, CGPoint(x: 398, y: 78)), (3.0, 3.8, CGPoint(x: 330, y: 200))]), left = 1500 - max(0, Int(t - 2.8))
        window("Chapter one", 300, 176) { VStack(alignment: .leading, spacing: 9) { Text("Chapter one").font(.system(size: 13, weight: .bold)); lines([250, 262, 240, 256, 190, 248, 262, 120]) }.padding(14) }.position(x: 256, y: 134)
        island(value([(0, Self.closed), (1.0, Self.wide), (2.85, 172)]), value([(0, 20), (1.0, 104), (2.85, 20)])) {
            card(2) {
                VStack(spacing: 9) {
                    HStack(spacing: 9) { Image(systemName: "timer").font(.system(size: 13)).foregroundStyle(Ink.focus).frame(width: 28, height: 28).background(Circle().fill(Ink.focus.opacity(0.14))); two("Start a focus session", "The time stays in your menu bar."); Spacer() }
                    HStack(spacing: 6) { chip("15 min"); chip("25 min", Ink.selected); chip("50 min"); Spacer(); Text("−   30   +").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 9).frame(height: 21).background(Capsule().fill(Ink.well)); chip("Start", Ink.focus, .black, down: abs(t - 2.6) < 0.12) }
                }
            }.frame(height: 104).opacity(seen(1.15, 2.9, fade: 0.12))
            slim("", String(format: "%d:%02d", left / 60, left % 60), Ink.focus, ring: 0.02 + max(0, t - 2.8) / 1500).frame(width: 172, height: 20).opacity(seen(3.05))
        }
        pointer(at, clicks: [2.6])
    }

    @ViewBuilder private var meeting: some View {
        let at = path(CGPoint(x: 360, y: 190), [(0.7, 1.5, CGPoint(x: 262, y: 10)), (2.1, 2.8, CGPoint(x: 386, y: 46)), (4.0, 4.8, CGPoint(x: 440, y: 214))])
        ZStack {
            window("Design review", 280, 160) {
                HStack(spacing: 8) { ForEach([("A", Color.purple), ("S", Color.teal)], id: \.0) { p in
                    RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.16)).overlay(Text(p.0).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).frame(width: 46, height: 46).background(Circle().fill(p.1.gradient)))
                } }.padding(10)
            }
        }.scaleEffect(0.95 + 0.05 * pop(3.7)).opacity(seen(3.7)).position(x: 256, y: 132)
        island(value([(0, 156), (1.5, Self.wide), (3.35, Self.closed)]), value([(0, 20), (1.5, 104), (3.35, 20)])) {
            slim("calendar", "5m", .purple.mix(.white, 0.45)).frame(width: 156, height: 20).opacity(1 - seen(1.5, fade: 0.1))
            card(1) {
                VStack(spacing: 6) {
                    well { Capsule().fill(.purple).frame(width: 3, height: 20); two("Design review", "In 5 minutes · Google Meet", size: 10.5); Spacer(); chip("Join", Ink.focus, .black, down: abs(t - 3.1) < 0.12) }
                    well { Image(systemName: "alarm.fill").font(.system(size: 11)).foregroundStyle(Ink.alarm); Text("Alarm").font(.system(size: 10.5, weight: .semibold)); Spacer(); Text("7:00 AM").font(.system(size: 9)).foregroundStyle(Ink.secondary); chip("Set", Ink.alarm.opacity(0.25), Ink.alarm) }
                }
            }.frame(height: 104).opacity(seen(1.65, 3.4, fade: 0.12))
        }
        pointer(at, clicks: [3.1])
    }

    @ViewBuilder private var desktops: some View {
        let grab = CGPoint(x: 150, y: 112), slot = CGPoint(x: 330, y: 70)
        let at = path(CGPoint(x: 210, y: 214), [(0.2, 0.9, grab), (1.2, 2.1, CGPoint(x: 256, y: 28)), (2.6, 3.4, slot), (4.3, 4.6, CGPoint(x: 344, y: 74)), (5.6, 6.4, CGPoint(x: 420, y: 210))])
        let small = 1 - 0.66 * go(1.9, 0.5), held = t > 1.0 && t < 4.0
        // Held by its title bar, so it follows the pointer from there.
        plan.position(x: grab.x + 30, y: grab.y + 45).opacity(t < 1.05 ? 1 : 0)
        plan.position(x: 256 + 500 * (1 - go(5.3, 0.6)), y: 152)
        island(value([(0, Self.closed), (2.05, Self.wide), (6.2, Self.closed)]), value([(0, 20), (2.05, 116), (6.2, 20)])) {
            card(3) {
                HStack(spacing: 8) {
                    desk(1, here: t < 5.4, windows: t < 3.95 ? 1 : 0, lit: false)
                    desk(2, here: t >= 5.4, windows: t > 4.0 ? 1 : 0, lit: t > 3.1 && t < 4.1 || abs(t - 5.0) < 0.12)
                }.frame(height: 72)
            }.frame(height: 116).opacity(seen(2.2, 6.25))
        }
        if held { plan.scaleEffect(small, anchor: UnitPoint(x: 0.33, y: 0.07)).position(x: at.x + 30, y: at.y + 45) }
        pointer(at, clicks: [5.0], holds: [(1.0, 4.0)])
    }
    private var plan: some View {
        window("Budget", 176, 104) { HStack(alignment: .bottom, spacing: 9) { ForEach([26, 44, 34, 58, 48, 66], id: \.self) { h in RoundedRectangle(cornerRadius: 2).fill(.teal.gradient).frame(width: 15, height: CGFloat(h)) } }.padding(12).frame(maxHeight: .infinity, alignment: .bottom) }
    }
    private func desk(_ n: Int, here: Bool, windows: Int, lit: Bool) -> some View {
        HStack(spacing: 9) {
            ZStack {
                TourWallpaper(second: n == 2 ? 1 : 0).frame(width: 66, height: 44).clipShape(RoundedRectangle(cornerRadius: 5))
                ForEach(0..<windows, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.92)).frame(width: 28, height: 18).overlay(alignment: .top) { Color(white: 0.8).frame(height: 3.5) }.offset(x: CGFloat(i) * 9 - 4, y: CGFloat(i) * 7 - 2) }
            }
            VStack(alignment: .leading, spacing: 2) { Text("Desktop \(n)").font(.system(size: 9.5, weight: .semibold)); if here { Text("You're here").font(.system(size: 8)).foregroundStyle(Ink.tertiary) } }.fixedSize()
            Spacer(minLength: 0)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(lit ? Ink.selected : Ink.well))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(lit ? 0.8 : 0), lineWidth: 1.5))
    }

    @ViewBuilder private var devices: some View {
        let at = path(CGPoint(x: 360, y: 190), [(0.2, 0.95, CGPoint(x: 262, y: 10)), (1.4, 2.0, CGPoint(x: 328, y: 13)), (4.9, 5.7, CGPoint(x: 400, y: 200))])
        island(value([(0, Self.closed), (0.9, Self.wide), (5.5, Self.closed)]), value([(0, 20), (0.9, 104), (2.3, 126), (5.5, 20)])) {
            card(t < 2.3 ? 1 : -1, battery: t > 2.2) {
                if t < 2.3 { well { Image(systemName: "calendar").font(.system(size: 11)); Text("No more meetings this week").font(.system(size: 10.5, weight: .medium)); Spacer() } }
                else { VStack(spacing: 5) { gear("airpodspro", "AirPods Pro", "Connected", 82, Ink.focus); gear("magicmouse.fill", "Magic Mouse", "Charge it soon", 14, Ink.alarm); gear("laptopcomputer", "This Mac", "On battery", 53, .white) } }
            }.frame(height: t < 2.3 ? 104 : 126).opacity(seen(1.05, 5.55))
        }
        pointer(at, clicks: [2.25])
    }
    private func gear(_ symbol: String, _ name: String, _ detail: String, _ level: Int, _ tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 25, height: 25).background(Circle().fill(Ink.fill)); two(name, detail, size: 10); Spacer()
            Text("\(level)%").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(tint).padding(.horizontal, 9).frame(height: 18).background(Capsule().fill(Ink.well))
        }
    }

    @ViewBuilder private var privacy: some View {
        let on = t > 1.95 && t < 5.9
        site.position(x: 180, y: 130)
        paper.opacity(1 - seen(1.95, fade: 0.16)).position(x: 392, y: 108)
        island(value([(0, 230), (1.95, 176), (5.9, 230)]), 20) {
            HStack { Image(systemName: "calendar").foregroundStyle(.purple.mix(.white, 0.45)); Text("Dinner with Ada").lineLimit(1); Spacer(); Text("25m") }.font(.system(size: 9.5, weight: .semibold)).padding(.horizontal, 11).frame(width: 230, height: 20).opacity(on ? 0 : 1)
            HStack { Image(systemName: "eye.slash.fill"); Spacer(); Text("Privacy on") }.font(.system(size: 9.5, weight: .semibold)).padding(.horizontal, 11).frame(width: 176, height: 20).opacity(on ? seen(2.0, 5.95) : 0)
        }
        keys(Keys.combo(3).caps, 1.65); keys(Keys.combo(3).caps, 5.6)
    }

    @ViewBuilder private var light: some View {
        let glow = seen(1.4, 5.2, fade: 0.45)
        Group {
            Rectangle().strokeBorder(Ink.focus, lineWidth: 16).blur(radius: 14)
            Rectangle().strokeBorder(.white, lineWidth: 2).blur(radius: 2)
        }.opacity(glow * (0.75 + 0.25 * sin(t * 3)))
        island(value([(0, Self.closed), (1.45, 176), (5.0, Self.closed)]), 20) { slim("bolt.fill", "64%", Ink.focus).frame(width: 176, height: 20).opacity(seen(1.6, 5.0)) }
        // A cable, coming in at the side.
        HStack(spacing: 0) {
            Rectangle().fill(Color(white: 0.92)).frame(width: 150, height: 7)
            RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 40, height: 22).overlay(Circle().fill(t > 1.4 ? .green : Color(white: 0.7)).frame(width: 5, height: 5))
            RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.75)).frame(width: 9, height: 13)
        }.shadow(color: .black.opacity(0.4), radius: 4, y: 3).position(x: 85 - 190 * (1 - go(0.5, 0.8)) - 95, y: 178)
    }

    @ViewBuilder private var login: some View {
        let at = path(CGPoint(x: 360, y: 190), [(3.0, 3.8, CGPoint(x: 262, y: 10))])
        island(value([(0, Self.closed), (2.2, 156), (3.75, Self.wide)]), value([(0, 20), (3.75, 104)])) {
            slim("calendar", "25m", .purple.mix(.white, 0.45)).frame(width: 156, height: 20).opacity(seen(2.35, 3.8))
            card(1) {
                VStack(spacing: 6) {
                    well { Capsule().fill(.purple).frame(width: 3, height: 20); two("Design review", "In 25 minutes · Google Meet", size: 10.5); Spacer(); chip("Join") }
                    well { Image(systemName: "alarm.fill").font(.system(size: 11)).foregroundStyle(Ink.alarm); Text("Alarm").font(.system(size: 10.5, weight: .semibold)); Spacer(); chip("Set", Ink.alarm.opacity(0.25), Ink.alarm) }
                }
            }.frame(height: 104).opacity(seen(3.9))
        }
        pointer(at).opacity(go(2.4, 0.2))
        ZStack {
            Color.black
            VStack(spacing: 20) {
                Image(systemName: "apple.logo").font(.system(size: 40))
                Capsule().fill(.white.opacity(0.22)).frame(width: 110, height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 110 * go(0.1, 1.4), height: 4) }
            }
        }.opacity(1 - go(1.6, 0.4))
    }
}

/// Your own desktop picture, small, so the tour looks like your Mac. A painted sky if it can't be read.
struct TourWallpaper: View {
    /// 0 is this desktop, 1 is the next one along.
    var second: CGFloat = 0
    @MainActor static var picture: NSImage? = {
        guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen), let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1100, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: small, size: .zero)
    }()
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                one.frame(width: g.size.width, height: g.size.height).clipped()
                one.colorMultiply(Color(red: 0.42, green: 0.52, blue: 0.95)).frame(width: g.size.width, height: g.size.height).clipped()
            }.offset(x: -g.size.width * second)
        }.clipped()
    }
    @ViewBuilder private var one: some View {
        if let picture = Self.picture { Image(nsImage: picture).resizable().scaledToFill() }
        else { LinearGradient(colors: [Color(red: 0.07, green: 0.16, blue: 0.27), Color(red: 0.13, green: 0.37, blue: 0.47), Color(red: 0.93, green: 0.62, blue: 0.42)], startPoint: .top, endPoint: .bottom) }
    }
}

/// Looks like a QR code and says nothing.
private struct TourCode: View {
    var body: some View {
        Canvas { c, size in
            let n = 17, s = size.width / CGFloat(n)
            func fill(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ color: Color = .black) { c.fill(Path(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: CGFloat(w) * s + 0.2, height: CGFloat(h) * s + 0.2)), with: .color(color)) }
            for y in 0..<n { for x in 0..<n where (x * 7 + y * 13 + x * y * 3 + (x ^ y)) % 5 < 2 { fill(x, y) } }
            for (x, y) in [(0, 0), (n - 5, 0), (0, n - 5)] { fill(x, y, 5, 5); fill(x + 1, y + 1, 3, 3, .white); fill(x + 2, y + 2) }
        }
    }
}

private extension Color {
    func mix(_ other: Color, _ amount: Double) -> Color {
        guard let a = NSColor(self).usingColorSpace(.sRGB), let b = NSColor(other).usingColorSpace(.sRGB) else { return self }
        return Color(nsColor: a.blended(withFraction: amount, of: b) ?? a)
    }
}
