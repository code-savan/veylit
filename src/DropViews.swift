// Veylit Drop — interface. Built from the island's own pieces (Ink, Motion,
// chips, icon buttons, rings) so it reads as part of Veylit, not a dashboard.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropModel {
    /// Height of the Drop card inside the expanded island.
    var cardHeight: CGFloat {
        if guide != nil { return 194 }
        if link != nil { return 112 }
        if phoneInvite != nil { return 124 }
        let rows = min(transfers.count, 2)
        let picker = !staged.isEmpty || transfers.isEmpty
        var h = CGFloat(rows) * 50
        if !staged.isEmpty { h += 44 }
        if picker { h += 112 }
        let sections = rows + (staged.isEmpty ? 0 : 1) + (picker ? 1 : 0)
        h += CGFloat(max(0, sections - 1)) * Space.s
        if lastError != nil && picker { h += 18 }
        return max(picker ? 96 : 50, min(h, 256))
    }
}

// MARK: - Card

struct DropCard: View {
    var body: some View {
        let m = DropModel.shared
        VStack(spacing: Space.s) {
            if let trouble = m.guide {
                DropGuide(trouble: trouble).transition(.materialize)
            } else if let link = m.link {
                LinkPanel(link: link).transition(.materialize)
            } else if let invite = m.phoneInvite {
                PhonePanel(invite: invite).transition(.materialize)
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
                Text(DropFormat.bytes(m.stagedBytes) + (m.staged.contains { $0.hasDirectoryPath } ? " · folders go to PCs as .zip" : ""))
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
                Text(armed ? "Send to" : "Drop files here to send them to a PC or phone")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(armed ? Ink.secondary : Ink.primary)
                Spacer(minLength: 4)
                Button { m.showGuide(.setup) } label: { Image(systemName: "questionmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.secondary) }
                    .buttonStyle(IconButtonStyle(size: 22)).help("How to set up the other device").accessibilityLabel("How to set up the other device")
                if m.discovering {
                    ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 14, height: 14)
                } else {
                    Button { m.beginDiscovery(); DispatchQueue.main.asyncAfter(deadline: .now() + 20) { m.endDiscovery() } } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .bold))
                    }.buttonStyle(IconButtonStyle(size: 20)).help("Look for devices")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    if m.linkIsBest { LinkTile(armed: armed, best: true) }
                    ForEach(m.offered) { d in DeviceTile(device: d, armed: armed).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                    ForEach(m.absentRemembered.prefix(m.offered.isEmpty ? 2 : 1)) { r in GhostTile(device: r, armed: armed) }
                    PhoneTile(armed: armed)
                    if P.dropLink && !m.linkIsBest { LinkTile(armed: armed) }
                    if m.offered.isEmpty { SearchHint().padding(.leading, 4) }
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
            Text(m.searchingLong ? "Nothing found yet" : "Looking for devices…").font(.system(size: 12, weight: .semibold))
            Text(m.networkNote ?? m.bluetoothNote ?? (m.searchingLong ? "For a phone, choose Android phone. A PC's Wi-Fi is usually set to Public." : "Windows PCs need two settings first. Android phones just scan a code."))
                .font(.system(size: 11)).foregroundStyle(Ink.tertiary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Show Me How") { m.showGuide(m.searchingLong ? .notFound : .setup) }.buttonStyle(ChipButtonStyle())
                if m.bluetoothNote != nil && m.canAskForBluetooth {
                    Button(IslandModel.shared.compact ? "Bluetooth" : "Allow Bluetooth") { m.requestBluetooth() }.buttonStyle(ChipButtonStyle())
                }
            }
            .padding(.top, 3)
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
                            .frame(width: 16, height: 16).background(Circle().fill(method.fast ? Ink.drop : Color.white.opacity(0.85)))
                            .offset(x: 3, y: 2)
                    }
                }
                Text(device.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85).frame(height: 14)
                Text(method?.short ?? "Unavailable").font(.system(size: 10)).foregroundStyle(method?.fast == true ? Ink.drop : Ink.tertiary).lineLimit(1)
            }
            .frame(width: 92, height: 80, alignment: .top)
            .opacity(armed && method != nil ? 1 : 0.7)
        }
        .buttonStyle(HoverLiftStyle())
        .disabled(!armed || method == nil || busy)
        .help("\(device.name) · \(device.kind)\(m.isRemembered(device) ? " · sent before" : "") · \(device.methods.map(\.title).joined(separator: ", "))\nNot yours? Right-click to hide it.")
        .contextMenu {
            Text(device.kind)
            ForEach(device.methods) { mtd in
                Button("Send via \(mtd.title)") { m.send(to: device, method: mtd) }.disabled(!armed)
            }
            Divider()
            Button("Hide This Device") { m.hide(device) }
            if m.isRemembered(device) { Button(device.isPhone ? "Forget This Phone" : "Forget This PC") { m.forget(device.memoryKey) } }
        }
        .accessibilityLabel("Send to \(device.name), \(device.kind), \(method?.title ?? "unavailable")")
    }
}

/// A device sent to before that isn't around right now. A phone never is until
/// it scans, so its tile goes straight to the code.
private struct GhostTile: View {
    let device: RememberedDevice
    var armed: Bool
    private var scans: Bool { device.isPhone && armed }
    var body: some View {
        Button {
            let m = DropModel.shared
            if scans { m.invitePhone() } else { m.showGuide(.notFound, phone: device.isPhone) }
        } label: { tile }
            .buttonStyle(HoverLiftStyle())
            .help(scans ? "Show a code for \(device.name) to scan." : "\(device.name) isn't nearby. Click for what to check.")
            .accessibilityLabel(scans ? "\(device.name). Shows a code to scan." : "\(device.name), not nearby. Shows what to check.")
    }
    private var tile: some View {
        VStack(spacing: 4) {
            Image(systemName: device.symbol).font(.system(size: 19, weight: .medium))
                .foregroundStyle(Ink.tertiary).frame(width: 44, height: 44)
                .background(Circle().strokeBorder(Ink.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            Text(device.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.tertiary).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85).frame(height: 14)
            Text(scans ? "Scan to send" : "Not nearby").font(.system(size: 10)).foregroundStyle(Ink.tertiary)
        }
        .frame(width: 92, height: 80, alignment: .top)
    }
}

/// Shows the code a phone scans to receive the files.
private struct PhoneTile: View {
    var armed: Bool
    var body: some View {
        Button { DropModel.shared.invitePhone() } label: {
            VStack(spacing: 4) {
                Image(systemName: "smartphone").font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44)
                    .background(Circle().fill(Ink.fill))
                Text("Android phone").font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 14)
                Text("Scan to send").font(.system(size: 10)).foregroundStyle(Ink.tertiary)
            }
            .frame(width: 92, height: 80, alignment: .top)
            .opacity(armed ? 1 : 0.7)
        }
        .buttonStyle(HoverLiftStyle())
        .disabled(!armed)
        .help("Show a code to scan with the phone's camera. Uses Android's own Quick Share, nothing to install.")
        .accessibilityLabel("Send to an Android phone. Shows a code to scan.")
    }
}

private struct LinkTile: View {
    var armed: Bool
    var best = false
    var body: some View {
        Button { DropModel.shared.shareLink() } label: {
            VStack(spacing: 4) {
                Image(systemName: "qrcode").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44)
                    .foregroundStyle(best ? Ink.drop : Color.primary).background(Circle().fill(best ? Ink.drop.opacity(0.18) : Ink.fill))
                Text("Link").font(.system(size: 11, weight: .medium)).frame(height: 14)
                Text(best ? "Fastest" : "Any browser").font(.system(size: 10, weight: best ? .semibold : .regular)).foregroundStyle(best ? Ink.drop : Ink.tertiary)
            }
            .frame(width: 92, height: 80, alignment: .top)
            .opacity(armed ? 1 : 0.7)
        }
        .buttonStyle(HoverLiftStyle())
        .disabled(!armed)
        .help(best ? "Usually the quickest way for big files. Open the link in any browser on the other device, on the same network." : "Make a download link for a device on this network. Works in any browser, nothing to install.")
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
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(t.method.fast ? Ink.drop : Ink.secondary)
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
        case .waiting where t.method == .bluetoothPush: return "On the PC: Bluetooth icon › Receive a File"
        case .waiting where t.device.isPhone && t.pin != nil: return "Accept on \(name) · PIN \(t.pin!)"
        case .waiting where t.waitingLong: return "No answer yet. Check \(name)'s notifications"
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
        case .failed(let m): return t.trouble?.summary(on: t.device.isPhone ? .android : .windows11) ?? m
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
                if let trouble = t.trouble { helpChip("Fix This", trouble).padding(.trailing, 4) }
                Button { m.retry(t) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Try again")
                Button { m.dismiss(t) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24)).help("Dismiss")
            }
        case .done, .cancelled:
            Button { m.dismiss(t) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(IconButtonStyle(size: 24)).help("Dismiss")
        default:
            HStack(spacing: 6) {
                if t.phase == .waiting && t.waitingLong { helpChip("Help", t.method == .bluetoothPush ? .push : .declined) }
                if t.phase == .sending && t.method == .bluetooth { helpChip("Speed Up", .slow) }
                if t.phase == .sending && t.slowGoing {
                    Button("Use Link") { m.switchToLink(t) }.buttonStyle(ChipButtonStyle()).fixedSize()
                        .help("Stops this send and makes a download link for the same files, which is usually faster. Starts from the beginning.")
                }
                Button { m.cancel(t) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Cancel")
            }
        }
    }

    private func helpChip(_ title: String, _ trouble: DropTrouble) -> some View {
        Button(title) { DropModel.shared.showGuide(trouble, phone: t.device.isPhone) }.buttonStyle(ChipButtonStyle()).fixedSize()
    }
}

// MARK: - Phone

/// The code for a phone to scan. The files go over as soon as it does.
private struct PhonePanel: View {
    let invite: DropPhoneInvite
    var body: some View {
        let m = DropModel.shared
        HStack(spacing: Space.l) {
            Group {
                if let qr = invite.qr { Image(nsImage: qr).interpolation(.none).resizable() }
                else { Image(systemName: "qrcode").font(.system(size: 40)) }
            }
            .frame(width: 104, height: 104)
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
            .accessibilityLabel("QR code for the phone")
            VStack(alignment: .leading, spacing: 4) {
                Text("Scan with the phone's camera").font(.system(size: 14, weight: .semibold))
                Text(m.networkNote ?? "Tap the link it shows. Both need the same Wi-Fi.").font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 12, height: 12)
                    Text("\(m.staged.count == 1 ? m.staged[0].lastPathComponent : "\(m.staged.count) items") · \(DropFormat.bytes(m.stagedBytes))")
                        .font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1).truncationMode(.middle).monospacedDigit()
                }
                HStack(spacing: 6) {
                    Button("AirDrop") { let files = m.staged; m.closeInvite(); Activities.shared.airDrop(files) }.buttonStyle(ChipButtonStyle())
                        .help("Some newer Android phones can receive AirDrop. Set the phone to Everyone for 10 minutes first.")
                    Button("Help") { m.closeInvite(); m.showGuide(.notFound, phone: true) }.buttonStyle(ChipButtonStyle())
                    Button("Cancel") { m.closeInvite() }.buttonStyle(ChipButtonStyle())
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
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
                Text("Open this on the other device").font(.system(size: 14, weight: .semibold))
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
                    Image(systemName: "lock.open").font(.system(size: 10)).foregroundStyle(Ink.tertiary)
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
            target(.drop, symbol: "paperplane.fill", title: "Drop", detail: "Send to a PC or phone", active: zone == .drop)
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

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: DroppedFiles.types) }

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
        guard P.drop else { return DropProposal(operation: .copy) }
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
        let providers = info.itemProviders(for: DroppedFiles.types), drag = NSPasteboard(name: .drag)
        if !toDrop {
            let ok = Activities.shared.accept(providers, pasteboard: drag)
            IslandController.shared?.open(.shelf, pinned: false)
            return ok
        }
        DroppedFiles.read(providers, pasteboard: drag, for: .drop) { urls, lost in
            DropModel.shared.stage(urls)
            if lost > 0 { DropModel.shared.lastError = "Something you dropped couldn't be read. Try dragging the saved file." }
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
                Text("\(Int((t.progress * 100).rounded(.down)))%").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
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
                Text(p?.detail ?? "").font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Settings

struct DropPane: View {
    @AppStorage("dropEnabled") private var enabled = Module.onByDefault
    @AppStorage("dropAutoDiscover") private var autoDiscover = true
    @AppStorage("dropPreference") private var preference = DropPreference.automatic.rawValue
    @AppStorage("dropBluetoothPush") private var push = true
    @AppStorage("dropLink") private var linkOn = true
    @AppStorage("dropLinkMinutes") private var minutes = 15
    @AppStorage("dropNotify") private var notify = true
    @AppStorage("dropSendAhead") private var ahead = false
    @AppStorage("dropKeepHistory") private var keepHistory = true
    @State private var confirming = false

    var body: some View {
        let m = DropModel.shared
        Form {
            Section { PaneHeader(pane: .drop, detail: "Send files to Windows PCs and Android phones with the sharing they already have: Nearby sharing and Quick Share. Nothing to install on the other device.") }
            Section {
                Toggle("Veylit Drop", isOn: Binding(get: { enabled }, set: { on in
                    if !on, m.activeTransfer != nil { confirming = true } else { enabled = on; Module.drop.changed() }
                }))
                .confirmationDialog("Files are still being sent.", isPresented: $confirming) {
                    Button("Stop Sending and Turn Off", role: .destructive) { enabled = false; Module.drop.changed() }
                }
                Toggle("Look for devices automatically", isOn: $autoDiscover).disabled(!enabled)
                Picker("Connect using", selection: $preference) {
                    ForEach(DropPreference.allCases) { Text($0.title).tag($0.rawValue) }
                }.disabled(!enabled)
                Toggle("Show when a send finishes", isOn: $notify).disabled(!enabled)
            } footer: {
                Text("Veylit looks only while the Drop tab is open or files are being dragged. Automatic uses your network first and Bluetooth only when a PC can't be reached over it. Android phones always use your network.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DropSetupSection()
            if P.testCopy {
                Section("Speed test") {
                    Toggle("Try sending ahead", isOn: $ahead)
                    Text("Only in this test copy. After a send, the history below shows how fast the PC asked for data.").font(.caption).foregroundStyle(.secondary)
                }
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
                Toggle("Only show devices I've sent to before", isOn: Binding(get: { m.knownOnly }, set: { m.knownOnly = $0 })).disabled(!enabled)
                ForEach(m.hidden.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }, id: \.key) { key, name in
                    LabeledContent(name) { Button("Show Again") { m.unhide(key) }.buttonStyle(.borderless) }
                }
            } header: { Text("Other people's devices") } footer: {
                Text("Right-click a device in the island to hide it. Hidden devices wait here.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if m.remembered.isEmpty { Text("Devices you send to appear here.").foregroundStyle(.secondary) }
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
                                Text([r.kind, r.lastMethod.title, r.fingerprint.map { "ID \($0.prefix(11))" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: r.symbol) }
                    }
                }
                if !m.remembered.isEmpty { Button("Forget All Devices…", role: .destructive) { m.forgetAll() } }
            } header: { Text("Remembered devices") }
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
                    Label("Nearby sharing and Quick Share are end-to-end encrypted. Files go straight to the other device; nothing is uploaded anywhere.", systemImage: "lock.fill")
                    Label("Veylit makes a fresh device certificate each launch, so PCs can't track this Mac. It remembers each PC's ID to notice if it changes.", systemImage: "person.badge.shield.checkmark")
                    Label("Each code for a phone works for one send. When a phone asks before accepting, check that its PIN matches the one here.", systemImage: "qrcode")
                    Label("Download links work only on your network, expire on their own and serve just the files you chose. They aren't encrypted on the network.", systemImage: "link")
                    Label("No analytics. History stays on this Mac.", systemImage: "hand.raised.fill")
                }
                .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Privacy & security") }
        }
        .formStyle(.grouped)
    }
}
