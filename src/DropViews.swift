// Veylit Drop — interface. Built from the island's own pieces (Ink, Motion,
// chips, icon buttons, rings) so it reads as part of Veylit, not a dashboard.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropModel {
    /// Height of the Drop card inside the expanded island.
    var cardHeight: CGFloat {
        if link != nil { return 112 }
        let rows = min(transfers.count, 2)
        let picker = !staged.isEmpty || transfers.isEmpty
        var h = CGFloat(rows) * 50
        if !staged.isEmpty { h += 44 }
        if picker { h += 110 }
        let sections = rows + (staged.isEmpty ? 0 : 1) + (picker ? 1 : 0)
        h += CGFloat(max(0, sections - 1)) * Space.s
        if lastError != nil && picker { h += 18 }
        return max(picker ? 96 : 50, min(h, 250))
    }
}

// MARK: - Card

struct DropCard: View {
    var body: some View {
        let m = DropModel.shared
        VStack(spacing: Space.s) {
            if let link = m.link {
                LinkPanel(link: link).transition(.materialize)
            } else {
                ForEach(m.transfers.prefix(2)) { t in
                    TransferRow(t: t).transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
                if !m.staged.isEmpty { StagedRow().transition(.opacity) }
                if !m.staged.isEmpty || m.transfers.isEmpty { DevicePicker(armed: !m.staged.isEmpty) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.pick(Motion.morph), value: m.transfers.count)
        .onAppear { if P.dropAutoDiscover { m.beginDiscovery() } }
        .onDisappear { if P.dropAutoDiscover { m.endDiscovery() } }
    }
}

/// The files waiting to be sent.
private struct StagedRow: View {
    var body: some View {
        let m = DropModel.shared
        HStack(spacing: Space.m) {
            ZStack {
                ForEach(Array(m.staged.prefix(3).enumerated()), id: \.element) { i, url in
                    FileIcon(url: url, size: 32).rotationEffect(.degrees(Double(i) * 7 - 7)).offset(x: CGFloat(i) * 4)
                }
            }
            .frame(width: 44, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.staged.count == 1 ? m.staged[0].lastPathComponent : "\(m.staged.count) items")
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(DropFormat.bytes(m.stagedBytes) + (m.staged.contains { $0.hasDirectoryPath } ? " · folders go as .zip" : ""))
                    .font(.system(size: 11)).foregroundStyle(Ink.tertiary).monospacedDigit()
            }
            Spacer(minLength: 8)
            Button { m.clearStaged() } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)) }
                .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Clear")
        }
        .frame(height: 44)
    }
}

// MARK: - Devices

private struct DevicePicker: View {
    var armed: Bool
    var body: some View {
        let m = DropModel.shared
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(armed ? "Send to" : "Drop files on the island to send them to a PC")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.secondary)
                Spacer(minLength: 4)
                if m.discovering {
                    ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 14, height: 14)
                } else {
                    Button { m.beginDiscovery(); DispatchQueue.main.asyncAfter(deadline: .now() + 20) { m.endDiscovery() } } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .bold))
                    }.buttonStyle(IconButtonStyle(size: 20)).help("Look for PCs")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(m.devices) { d in DeviceTile(device: d, armed: armed).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                    ForEach(m.absentRemembered.prefix(m.devices.isEmpty ? 2 : 1)) { r in GhostTile(device: r) }
                    if P.dropLink { LinkTile(armed: armed) }
                    if m.devices.isEmpty { SearchHint().padding(.leading, 4) }
                }
                .padding(.vertical, 2)
            }
            if let err = m.lastError {
                Text(err).font(.system(size: 11)).foregroundStyle(Ink.alarm).lineLimit(1)
            }
        }
    }
}

private struct SearchHint: View {
    var body: some View {
        let m = DropModel.shared
        VStack(alignment: .leading, spacing: 3) {
            Text(m.searchingLong ? "No PCs found yet" : "Looking for PCs…").font(.system(size: 12, weight: .semibold))
            Text(m.bluetoothNote ?? "On the PC: Settings › System › Nearby sharing › Everyone nearby, on the same Wi-Fi.")
                .font(.system(size: 10.5)).foregroundStyle(Ink.tertiary).fixedSize(horizontal: false, vertical: true)
            if m.bluetoothNote != nil && m.canAskForBluetooth {
                Button("Allow Bluetooth") { m.requestBluetooth() }.buttonStyle(ChipButtonStyle()).controlSize(.small)
            }
        }
        .frame(width: 236, height: 84, alignment: .leading)
    }
}

private struct DeviceTile: View {
    let device: DropDevice
    var armed: Bool
    var body: some View {
        let m = DropModel.shared
        let busy = m.transfers.contains { $0.active && $0.device.id == device.id }
        let method = m.plan(for: device, forced: nil).first
        Button { m.send(to: device) } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: device.symbol).font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(busy ? Ink.drop.opacity(0.28) : Ink.fill))
                    if let method {
                        Image(systemName: method.symbol).font(.system(size: 7.5, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 16, height: 16).background(Circle().fill(method == .wifi ? Ink.drop : Color.white.opacity(0.85)))
                            .offset(x: 3, y: 2)
                    }
                }
                Text(device.name).font(.system(size: 10.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                    .frame(height: 26, alignment: .top)
                Text(method?.short ?? "Unavailable").font(.system(size: 9.5)).foregroundStyle(method == .wifi ? Ink.drop : Ink.tertiary).lineLimit(1)
            }
            .frame(width: 84, height: 90)
            .opacity(armed && method != nil ? 1 : 0.45)
        }
        .buttonStyle(HoverLiftStyle())
        .disabled(!armed || method == nil || busy)
        .help("\(device.name) · \(device.kind)\(m.isRemembered(device) ? " · sent before" : "") · \(device.methods.map(\.title).joined(separator: ", "))")
        .contextMenu {
            Text(device.kind)
            ForEach(device.methods) { mtd in
                Button("Send via \(mtd.title)") { m.send(to: device, method: mtd) }.disabled(!armed)
            }
            if m.isRemembered(device) { Divider(); Button("Forget This PC") { m.forget(device.id) } }
        }
        .accessibilityLabel("Send to \(device.name), \(device.kind), \(method?.title ?? "unavailable")")
    }
}

/// A PC sent to before that isn't around right now.
private struct GhostTile: View {
    let device: RememberedDevice
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: device.cdpType.map { DropDeviceInfo.describe(type: $0).symbol } ?? "desktopcomputer").font(.system(size: 19, weight: .medium))
                .foregroundStyle(Ink.tertiary).frame(width: 44, height: 44)
                .background(Circle().strokeBorder(Ink.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            Text(device.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Ink.tertiary).lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 26, alignment: .top)
            Text("Not nearby").font(.system(size: 9.5)).foregroundStyle(Ink.quaternary)
        }
        .frame(width: 84, height: 90)
        .help("\(device.name) isn't nearby. Wake it and turn on Nearby sharing.")
    }
}

private struct LinkTile: View {
    var armed: Bool
    var body: some View {
        Button { DropModel.shared.shareLink() } label: {
            VStack(spacing: 4) {
                Image(systemName: "qrcode").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44).background(Circle().fill(Ink.fill))
                Text("Link").font(.system(size: 10.5, weight: .medium)).frame(height: 26, alignment: .top)
                Text("Any browser").font(.system(size: 9.5)).foregroundStyle(Ink.tertiary)
            }
            .frame(width: 84, height: 90)
            .opacity(armed ? 1 : 0.45)
        }
        .buttonStyle(HoverLiftStyle())
        .disabled(!armed)
        .help("Make a download link for a PC on this network. Works in any browser, nothing to install.")
    }
}

// MARK: - Transfers

private struct TransferRow: View {
    let t: DropTransfer
    var body: some View {
        HStack(spacing: Space.m) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let img = t.thumbnail { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) }
                    else if let u = t.urls.first { FileIcon(url: u, size: 36) }
                }
                .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                badge.offset(x: 4, y: 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(t.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Label(t.method.short, systemImage: t.method.symbol).labelStyle(.titleAndIcon)
                        .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(t.method == .wifi ? Ink.drop : Ink.secondary)
                        .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Ink.fill))
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(detailInk).lineLimit(1).monospacedDigit()
                    .contentTransition(.numericText())
                if !t.phase.finished { bar }
            }
            action
        }
        .frame(height: 50)
        .help(t.note ?? "")
    }

    @ViewBuilder private var badge: some View {
        switch t.phase {
        case .done: Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, Ink.focus).font(.system(size: 15)).transition(.scale.combined(with: .opacity))
        case .declined, .failed: Image(systemName: "exclamationmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, Ink.alarm).font(.system(size: 15))
        default: EmptyView()
        }
    }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                if t.phase == .sending || t.progress > 0 {
                    Capsule().fill(Ink.drop).frame(width: max(4, g.size.width * t.progress))
                } else {
                    Capsule().fill(Ink.drop.opacity(0.5)).frame(width: g.size.width * 0.25).phaseAnimator([0, 1]) { v, p in v.offset(x: p * g.size.width * 0.75) } animation: { _ in .easeInOut(duration: 1.1) }
                }
            }
        }
        .frame(height: 3)
        .animation(.linear(duration: 0.1), value: t.progress)
    }

    private var detail: String {
        let name = t.device.name
        switch t.phase {
        case .preparing: return "Preparing…"
        case .connecting: return t.note?.hasSuffix("…") == true ? t.note! : "Connecting to \(name)…"
        case .waiting: return "Waiting for \(name) to accept…"
        case .sending:
            var s = "\(DropFormat.bytes(t.bytes)) of \(DropFormat.bytes(t.totalBytes))"
            if t.speed > 0 { s += " · \(DropFormat.speed(t.speed))" }
            if let eta = t.eta { s += " · \(DropFormat.eta(eta))" }
            return s
        case .done:
            let secs = t.sendingSince.map { (t.finishedAt ?? Date()).timeIntervalSince($0) } ?? 0
            return "Sent to \(name) · \(DropFormat.bytes(t.totalBytes)) in \(DropFormat.duration(secs))"
        case .declined: return "\(name) declined"
        case .cancelled: return "Cancelled"
        case .failed(let m): return m
        }
    }
    private var detailInk: Color {
        switch t.phase { case .failed, .declined: return Ink.alarm; case .done: return Ink.secondary; default: return Ink.secondary }
    }

    @ViewBuilder private var action: some View {
        let m = DropModel.shared
        switch t.phase {
        case .failed, .declined:
            HStack(spacing: 2) {
                Button { m.retry(t) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Try again")
                Button { m.dismiss(t) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24)).help("Dismiss")
            }
        case .done, .cancelled:
            Button { m.dismiss(t) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(IconButtonStyle(size: 24)).help("Dismiss")
        default:
            Button { m.cancel(t) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)) }
                .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Cancel")
        }
    }
}

// MARK: - Link

private struct LinkPanel: View {
    let link: DropLinkState
    @State private var copied = false
    var body: some View {
        HStack(spacing: Space.l) {
            Group {
                if let qr = link.qr { Image(nsImage: qr).interpolation(.none).resizable() }
                else { Image(systemName: "qrcode").font(.system(size: 40)) }
            }
            .frame(width: 84, height: 84)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
            .accessibilityLabel("QR code for the download link")
            VStack(alignment: .leading, spacing: 5) {
                Text("Open this on the PC").font(.system(size: 14, weight: .semibold))
                Text(link.url.absoluteString).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                TimelineView(.periodic(from: .now, by: 15)) { ctx in
                    let mins = max(0, Int(link.expires.timeIntervalSince(ctx.date) / 60) + 1)
                    Text("\(link.names.count == 1 ? link.names[0] : "\(link.names.count) files") · \(DropFormat.bytes(link.bytes))"
                         + (link.downloads > 0 ? " · downloaded \(link.downloads)×" : "") + " · \(mins) min left")
                        .font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1).monospacedDigit()
                }
                HStack(spacing: 6) {
                    Button(copied ? "Copied" : "Copy Link") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                        withAnimation(Motion.snappy) { copied = true }; haptic()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation(Motion.snappy) { copied = false } }
                    }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.drop))
                    Button("Stop Sharing") { DropModel.shared.stopLink() }.buttonStyle(ChipButtonStyle())
                    Spacer(minLength: 0)
                    Image(systemName: "lock.open").font(.system(size: 10)).foregroundStyle(Ink.quaternary)
                        .help("Same-network link. Not encrypted on the network; only someone with the link can download, and it expires.")
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Drag targets

/// While files are dragged over the island: keep them on the Shelf, or send
/// them with Drop. The half under the pointer lights up.
struct DragTargets: View {
    var body: some View {
        let zone = IslandModel.shared.dragZone
        HStack(spacing: 10) {
            target(.shelf, symbol: "tray.and.arrow.down.fill", title: "Shelf", detail: "Keep it handy", active: zone == .shelf)
            target(.drop, symbol: "paperplane.fill", title: "Drop", detail: "Send to a PC nearby", active: zone == .drop)
        }
        .animation(Motion.pick(Motion.snappy), value: zone)
    }

    private func target(_ z: DragZone, symbol: String, title: String, detail: String, active: Bool) -> some View {
        let tint = z == .drop ? Ink.drop : Color.white
        return VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(active ? tint : Ink.secondary)
                .symbolEffect(.bounce, value: active)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(Ink.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(active ? tint.opacity(z == .drop ? 0.14 : 0.08) : Color.white.opacity(0.025)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(active ? tint.opacity(0.7) : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: active ? 1.5 : 1, dash: active ? [] : [5, 4])))
        .scaleEffect(active ? 1 : 0.97)
    }
}

/// Routes a drop on the island to the Shelf or to Drop by which half the
/// pointer is over.
struct IslandDropDelegate: DropDelegate {
    var width: CGFloat

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [UTType.fileURL]) }

    func dropEntered(info: DropInfo) {
        let model = IslandModel.shared
        model.dropTargeted = true
        if P.drop {
            model.dragZone = zone(info)
            DropModel.shared.beginDiscovery()
            IslandController.shared?.expand(pinned: false)
        } else {
            IslandController.shared?.open(.shelf, pinned: false)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let z = zone(info)
        if IslandModel.shared.dragZone != z { IslandModel.shared.dragZone = z; haptic() }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        IslandModel.shared.dropTargeted = false
        if P.drop { DropModel.shared.endDiscovery() }
    }

    func performDrop(info: DropInfo) -> Bool {
        let model = IslandModel.shared
        let toDrop = P.drop && model.dragZone == .drop
        model.dropTargeted = false
        if P.drop { DropModel.shared.endDiscovery() }
        let providers = info.itemProviders(for: [UTType.fileURL])
        if !toDrop {
            let ok = Activities.shared.accept(providers)
            IslandController.shared?.open(.shelf, pinned: false)
            return ok
        }
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                let url: URL? = (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (value as? URL)
                guard let url, url.isFileURL else { return }
                Task { @MainActor in DropModel.shared.stage([url]) }
            }
        }
        IslandController.shared?.open(.drop, pinned: true)
        haptic(.levelChange)
        return !providers.isEmpty
    }

    private func zone(_ info: DropInfo) -> DragZone { info.location.x < width / 2 ? .shelf : .drop }
}

// MARK: - Compact and peek

struct DropCompactLeading: View {
    var body: some View {
        let m = DropModel.shared
        if m.link != nil && m.activeTransfer == nil {
            Image(systemName: "qrcode").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.drop)
        } else if let t = m.activeTransfer {
            ZStack {
                ProgressRing(progress: t.phase == .sending ? t.progress : 0, tint: Ink.drop, lineWidth: 2.2)
                Image(systemName: "arrow.up").font(.system(size: 6.5, weight: .black)).foregroundStyle(Ink.drop)
            }
            .frame(width: 15, height: 15)
            .symbolEffect(.pulse, options: .repeating, isActive: t.phase == .waiting || t.phase == .connecting)
        }
    }
}

struct DropCompactTrailing: View {
    var body: some View {
        let m = DropModel.shared
        if let t = m.activeTransfer {
            switch t.phase {
            case .sending:
                Text("\(Int((t.progress * 100).rounded(.down)))%").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Ink.drop).contentTransition(.numericText())
            default:
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.secondary)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
            }
        } else if let l = m.link {
            Text(l.downloads > 0 ? "\(l.downloads)↓" : "Link").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.drop)
        }
    }
}

struct DropPeekRow: View {
    var body: some View {
        let p = DropModel.shared.peek
        HStack(spacing: Space.m) {
            Image(systemName: p?.symbol ?? "paperplane.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(p?.tint ?? Ink.drop)
                .frame(width: 36, height: 36).background(Circle().fill((p?.tint ?? Ink.drop).opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(p?.title ?? "Drop").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(p?.detail ?? "").font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Settings

struct DropPane: View {
    @AppStorage("dropEnabled") private var enabled = true
    @AppStorage("dropAutoDiscover") private var autoDiscover = true
    @AppStorage("dropPreference") private var preference = DropPreference.automatic.rawValue
    @AppStorage("dropBluetoothPush") private var push = true
    @AppStorage("dropLink") private var linkOn = true
    @AppStorage("dropLinkMinutes") private var minutes = 15
    @AppStorage("dropNotify") private var notify = true
    @AppStorage("dropKeepHistory") private var keepHistory = true

    var body: some View {
        let m = DropModel.shared
        Form {
            Section { PaneHeader(pane: .drop, detail: "Send files to Windows PCs with their built-in Nearby sharing. Nothing to install on the PC: Windows shows its own Accept button.") }
            Section {
                Toggle("Veylit Drop", isOn: $enabled)
                Toggle("Look for PCs automatically", isOn: $autoDiscover).disabled(!enabled)
                Picker("Connect using", selection: $preference) {
                    ForEach(DropPreference.allCases) { Text($0.title).tag($0.rawValue) }
                }.disabled(!enabled)
                Toggle("Show when a send finishes", isOn: $notify).disabled(!enabled)
            } footer: {
                Text("Veylit looks only while the Drop tab is open or files are being dragged. Automatic uses your network first and Bluetooth only when the PC can't be reached over it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Other ways to send") {
                Toggle(isOn: $push) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bluetooth file transfer to paired PCs")
                        Text("Slow (Bluetooth speed). The PC must open “Receive files” first.").font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(!enabled)
                Toggle(isOn: $linkOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download links")
                        Text("For any PC or phone on the same network. Opens in a browser.").font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(!enabled)
                Picker("Links expire after", selection: $minutes) {
                    Text("5 minutes").tag(5); Text("15 minutes").tag(15); Text("1 hour").tag(60)
                }.disabled(!enabled || !linkOn)
            }
            Section {
                if m.remembered.isEmpty { Text("PCs you send to appear here.").foregroundStyle(.secondary) }
                ForEach(m.remembered) { r in
                    LabeledContent {
                        HStack(spacing: 10) {
                            Text(r.lastUsed, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                            Button("Forget") { m.forget(r.id) }.buttonStyle(.borderless)
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.name)
                                Text([r.cdpType.map { DropDeviceInfo.describe(type: $0).label }, r.lastMethod.title, r.fingerprint.map { "ID \($0.prefix(11))" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: r.cdpType.map { DropDeviceInfo.describe(type: $0).symbol } ?? "desktopcomputer") }
                    }
                }
                if !m.remembered.isEmpty { Button("Forget All PCs…", role: .destructive) { m.forgetAll() } }
            } header: { Text("Remembered PCs") }
            Section {
                Toggle("Keep transfer history", isOn: $keepHistory)
                if m.history.isEmpty { Text("Nothing sent yet.").foregroundStyle(.secondary) }
                ForEach(m.history.prefix(12)) { h in
                    LabeledContent {
                        Text(h.date, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary).monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(h.files.count == 1 ? h.files[0] : "\(h.files.count) files") → \(h.device)").lineLimit(1)
                            Text([h.outcome, DropFormat.bytes(h.bytes), h.method.title, h.seconds > 0.5 && h.outcome == "Sent" ? DropFormat.speed(Double(h.bytes) / h.seconds) : nil, h.detail]
                                .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(h.outcome == "Sent" ? Color.secondary : Color.orange).lineLimit(2)
                        }
                    }
                }
                if !m.history.isEmpty { Button("Clear History…", role: .destructive) { m.clearHistory() } }
            } header: { Text("History") }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Nearby sharing is end-to-end encrypted (ECDH P-256, AES-128, HMAC-SHA256). Files go straight to the PC; nothing is uploaded anywhere.", systemImage: "lock.fill")
                    Label("Veylit makes a fresh device certificate each launch, so PCs can't track this Mac. It remembers each PC's ID to notice if it changes.", systemImage: "person.badge.shield.checkmark")
                    Label("Download links work only on your network, expire on their own and serve just the files you chose. They aren't encrypted on the network.", systemImage: "link")
                    Label("No analytics. History stays on this Mac.", systemImage: "hand.raised.fill")
                }
                .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Privacy & security") }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. On the PC open Settings › System › Nearby sharing and choose Everyone nearby.")
                    Text("2. Put both on the same Wi-Fi or network (set to Private on the PC), or turn on Bluetooth on both.")
                    Text("3. Drag files onto the island and drop them on Drop. Pick the PC, then Accept on the PC.")
                }.font(.callout).foregroundStyle(.secondary)
            } header: { Text("Setting up a PC") } footer: {
                Text("Works with Windows 10 (1803+) and Windows 11. Finder: right-click files › Services › Send with Veylit Drop.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
