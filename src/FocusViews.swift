// The Focus tab: the timer on top, your tasks underneath.

import AppKit
import SwiftUI

struct FocusCard: View {
    private static let row: CGFloat = 30, gap: CGFloat = 2, more: CGFloat = 22, rule: CGFloat = Space.s * 2 + 1

    @MainActor private static var timerHeight: CGFloat {
        let a = Activities.shared
        return a.completed ? 56 : (a.hasTimer ? 76 : 32)
    }
    /// How many tasks show before the list scrolls.
    @MainActor private static var shown: Int { Activities.shared.hasTimer ? 3 : 4 }
    @MainActor static var scrolls: Bool { !Activities.shared.privacy && FocusTasks.shared.listed.count > shown }
    @MainActor private static var listHeight: CGFloat {
        let n = FocusTasks.shared.listed.count
        return n == 0 ? 0 : CGFloat(min(n, shown)) * (row + gap) - gap + (n > shown ? more : 0)
    }
    @MainActor private static var hasNotice: Bool { FocusTasks.shared.gone != nil || FocusTasks.shared.trouble != nil }
    @MainActor static var height: CGFloat {
        guard !Activities.shared.privacy else { return timerHeight + Space.s }
        return timerHeight + rule + row + (listHeight == 0 ? 0 : gap + listHeight) + (hasNotice ? gap + row : 0)
    }

    var body: some View {
        let a = Activities.shared
        VStack(spacing: Space.s) {
            Group { if a.completed { done } else if a.hasTimer { running } else { ready } }.frame(height: Self.timerHeight)
            if !a.privacy {
                Rectangle().fill(Ink.hairline).frame(height: 1)
                VStack(spacing: Self.gap) {
                    AddTaskRow().frame(height: Self.row)
                    if Self.listHeight > 0 { list }
                    if Self.hasNotice { notice.frame(height: Self.row) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onDisappear { FocusTasks.shared.datePicking = nil }
    }

    // MARK: timer

    private var ready: some View {
        let a = Activities.shared, t = FocusTasks.shared
        return HStack(spacing: 6) {
            ForEach([15, 25, 50], id: \.self) { m in
                Button("\(m) min") { t.minutes = m }
                    .buttonStyle(t.minutes == m ? ChipButtonStyle(tinted: Ink.focus) : ChipButtonStyle())
                    .accessibilityAddTraits(t.minutes == m ? .isSelected : [])
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                Button { t.minutes = max(5, t.minutes - 5) } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 28)).accessibilityLabel("Shorter")
                Text("\(t.minutes) min").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(width: 54)
                    .contentTransition(.numericText())
                Button { t.minutes = min(180, t.minutes + 5) } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 28)).accessibilityLabel("Longer")
            }
            .background(Capsule().fill(Ink.fill))
            .accessibilityElement(children: .contain).accessibilityLabel("Length, \(t.minutes) minutes")
            Button("Start") { withAnimation(Motion.smooth) { a.start(minutes: t.minutes) }; haptic() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
        }
        .animation(Motion.snappy, value: t.minutes)
    }

    private var running: some View {
        let a = Activities.shared, t = FocusTasks.shared, paused = a.paused > 0
        return HStack(spacing: Space.l) {
            ZStack {
                ProgressRing(progress: a.progress, tint: paused ? Ink.secondary : Ink.focus, lineWidth: 5)
                Text(a.timerText).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 9)
                    .contentTransition(.numericText(countsDown: true))
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if let task = t.current, !a.privacy {
                        TickButton(task: task).padding(.leading, -6)
                        title(task)
                        Spacer(minLength: Space.s)
                        Text("\(t.spent(on: task, now: a.now).spentText) spent").font(.system(size: 12)).monospacedDigit().foregroundStyle(Ink.secondary).fixedSize()
                    } else {
                        Text(paused ? "Paused" : "Focusing").font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 28)
                HStack(spacing: Space.s) {
                    Button { a.togglePause() } label: { Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 13, weight: .semibold)) }
                        .buttonStyle(IconButtonStyle(size: 32, filled: true)).accessibilityLabel(paused ? "Resume" : "Pause")
                    Button("+5 min") { a.extend() }.buttonStyle(ChipButtonStyle())
                    Button("End") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
                    Spacer(minLength: 0)
                    Text(paused ? "Paused" : "Ends at \(a.endsAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Ink.secondary).lineLimit(1)
                    Button { a.awake.toggle() } label: {
                        Image(systemName: a.awake ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 12)).foregroundStyle(a.awake ? Ink.focus : Ink.secondary)
                    }
                    .buttonStyle(IconButtonStyle(size: 28, filled: a.awake))
                    .help(a.awake ? "Keeping your Mac awake" : "Keep Mac awake during the session").accessibilityLabel("Keep Mac awake during the session")
                }
            }
        }
    }

    private var done: some View {
        let a = Activities.shared, t = FocusTasks.shared
        return HStack(spacing: Space.m) {
            if let task = t.current, !a.privacy {
                TickButton(task: task)
                VStack(alignment: .leading, spacing: 3) {
                    title(task)
                    Text("Session complete · \(t.spent(on: task, now: a.now).spentText) spent").font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                }
            } else {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 28)).foregroundStyle(Ink.focus)
                Text("Session complete").font(.system(size: 15, weight: .semibold))
            }
            Spacer(minLength: Space.s)
            Button("Close") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
            Button("Again") { withAnimation(Motion.smooth) { a.start(minutes: t.session?.minutes ?? t.minutes, task: t.session?.task) } }
                .buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
        }
    }

    private func title(_ task: FocusTask) -> some View {
        let ticked = FocusTasks.shared.ticked.contains(task.id)
        return Text(task.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).strikethrough(ticked).foregroundStyle(ticked ? Ink.tertiary : Ink.primary).help(task.title)
    }

    // MARK: tasks

    private var list: some View {
        let t = FocusTasks.shared, tasks = t.listed, scrolls = Self.scrolls
        return ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(spacing: Self.gap) { ForEach(tasks) { TaskRow(task: $0).frame(height: Self.row).id($0.id) } }
            }
            .scrollIndicators(scrolls ? .automatic : .never).scrollDisabled(!scrolls)
            .frame(height: Self.listHeight)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: scrolls ? 0.84 : 1), .init(color: scrolls ? .clear : .black, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onChange(of: t.latest) { _, id in if let id { withAnimation(Motion.smooth) { scroller.scrollTo(id, anchor: .center) } } }
        }
    }

    @ViewBuilder private var notice: some View {
        if let gone = FocusTasks.shared.gone {
            HStack(spacing: Space.s) {
                Image(systemName: gone.completed ? "checkmark.circle.fill" : "trash").font(.system(size: 13)).foregroundStyle(gone.completed ? Ink.focus : Ink.secondary).frame(width: 28)
                Text("\(gone.completed ? "Completed" : "Deleted") “\(gone.task.title)”").font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                Spacer(minLength: Space.s)
                Button("Undo") { FocusTasks.shared.undo() }.buttonStyle(ChipButtonStyle()).help("Undo (⌘Z)").accessibilityLabel("Bring back \(gone.task.title)")
            }
        } else {
            Label(FocusTasks.shared.trouble == .unsaved ? "Your tasks can't be saved. They'll be gone when Veylit quits." : "Your tasks couldn't be read. The old file was kept.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(Ink.alarm).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AddTaskRow: View {
    @FocusState private var typing: Bool
    var body: some View {
        @Bindable var t = FocusTasks.shared
        HStack(spacing: 4) {
            Button { typing = true } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.secondary) }
                .buttonStyle(IconButtonStyle(size: 28)).accessibilityLabel("Add a task")
            TextField("New task", text: $t.draft, prompt: Text("Add a task").foregroundStyle(Ink.secondary)).textFieldStyle(.plain).font(.system(size: 13))
                .focused($typing)
                .onSubmit { t.add(t.draft); t.draft = ""; typing = true }
                .onChange(of: typing) { _, now in t.typing = now }
                .onDisappear { t.typing = false }
        }
    }
}

private struct TickButton: View {
    let task: FocusTask
    var body: some View {
        let ticked = FocusTasks.shared.ticked.contains(task.id)
        Button { FocusTasks.shared.tick(task.id); haptic() } label: {
            Image(systemName: ticked ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(ticked ? Ink.focus : Ink.secondary)
        }
        .buttonStyle(IconButtonStyle(size: 28)).accessibilityLabel("Complete \(task.title)")
    }
}

private struct TaskRow: View {
    let task: FocusTask
    @State private var hover = false
    @FocusState private var typing: Bool

    var body: some View {
        let t = FocusTasks.shared, spent = t.spent(on: task, now: Activities.shared.now)
        let switching = Activities.shared.inSession
        HStack(spacing: 4) {
            TickButton(task: task)
            title
            Spacer(minLength: Space.s)
            if spent >= 60 { Text("\(spent.spentText) spent").font(.system(size: 12)).monospacedDigit().foregroundStyle(Ink.secondary).fixedSize() }
            due
            Button { withAnimation(Motion.smooth) { t.focus(on: task.id) }; haptic() } label: {
                Image(systemName: switching ? "arrow.left.arrow.right" : "play.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(hover ? Ink.focus : Ink.secondary)
            }
            .buttonStyle(IconButtonStyle(size: 28))
            .help(switching ? "Switch session to this task" : "Focus for \(t.minutes) min")
            .accessibilityLabel(switching ? "Switch session to \(task.title)" : "Focus on \(task.title) for \(t.minutes) minutes")
        }
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.latest == task.id ? Ink.focus.opacity(0.22) : (hover ? Ink.fill : .clear)))
        .onHover { hover = $0 }
        .contextMenu {
            Button("Rename") { rename() }
            Menu("Due Date") { dates }
            Divider()
            Button("Delete") { t.remove(task.id, completed: false) }
        }
        .popover(isPresented: Binding(get: { t.datePicking == task.id }, set: { if !$0, t.datePicking == task.id { t.datePicking = nil } })) {
            DatePicker("Due date", selection: Binding(get: { task.due?.date() ?? Date() }, set: { t.setDue(task.id, Day($0)); t.datePicking = nil }), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().padding(Space.m)
        }
    }

    private func rename() {
        FocusTasks.shared.beginRename(task)
        IslandController.shared?.takeKeyboard()
        DispatchQueue.main.async { typing = true }
    }
    private func finish(saving: Bool) { if FocusTasks.shared.editing == task.id { FocusTasks.shared.finishRename(saving: saving) } }

    @ViewBuilder private var title: some View {
        @Bindable var t = FocusTasks.shared
        let ticked = t.ticked.contains(task.id)
        if t.editing == task.id {
            TextField("Task name", text: $t.editingTitle).textFieldStyle(.plain).font(.system(size: 13)).focused($typing)
                .onSubmit { finish(saving: true) }
                .onExitCommand { finish(saving: false) }
                .onChange(of: typing) { _, now in if !now { finish(saving: true) } }
                .onDisappear { finish(saving: true) }
        } else {
            Button { rename() } label: {
                Text(task.title).font(.system(size: 13)).lineLimit(1).strikethrough(ticked).foregroundStyle(ticked ? Ink.tertiary : Ink.primary)
            }
            .buttonStyle(.plain).help(task.title).accessibilityHint("Renames the task")
        }
    }

    @ViewBuilder private var dates: some View {
        let t = FocusTasks.shared
        Button("Today") { t.setDue(task.id, .from(today: 0)) }
        Button("Tomorrow") { t.setDue(task.id, .from(today: 1)) }
        Button("Pick a Date…") { t.datePicking = task.id }
        if task.due != nil { Divider(); Button("Remove Date") { t.setDue(task.id, nil) } }
    }

    private var due: some View {
        let late = (task.due?.daysAway() ?? 0) < 0
        return Menu { dates } label: {
            Group {
                if let day = task.due {
                    Text(day.label()).font(.system(size: 12, weight: late ? .semibold : .regular)).foregroundStyle(late ? Ink.alarm : Ink.secondary).lineLimit(1)
                } else {
                    Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(Ink.secondary).opacity(hover ? 1 : 0)
                }
            }
            .frame(width: 80, height: 28, alignment: .trailing).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Due date").accessibilityLabel("Due date for \(task.title)").accessibilityValue(task.due?.label() ?? "None")
    }
}
