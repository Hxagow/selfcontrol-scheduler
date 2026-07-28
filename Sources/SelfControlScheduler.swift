import AppKit
import Combine
import Darwin
import ServiceManagement
import SwiftUI

private struct ActiveWindow {
    let start: Date
    let end: Date

    var key: String {
        "\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))"
    }
}

enum StatusLight {
    case checking
    case success
    case paused
    case warning
    case error

    var color: Color {
        switch self {
        case .checking: return .orange
        case .success: return .green
        case .paused: return .gray
        case .warning: return .yellow
        case .error: return .red
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .checking: return "Checking"
        case .success: return "Working normally"
        case .paused: return "Paused"
        case .warning: return "Attention required"
        case .error: return "Error"
        }
    }
}

struct TimeSlot: Codable, Equatable, Identifiable {
    var id: UUID
    var start: Int
    var end: Int

    init(id: UUID = UUID(), start: Int, end: Int) {
        self.id = id
        self.start = start
        self.end = end
    }
}

struct DayPlan: Codable, Equatable, Identifiable {
    let id: Int
    var name: String
    var enabled: Bool
    var slots: [TimeSlot]

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, slots
        case firstStart, firstEnd, secondStart, secondEnd
    }

    init(id: Int, name: String, enabled: Bool, slots: [TimeSlot]) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.slots = slots
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        enabled = try container.decode(Bool.self, forKey: .enabled)

        if let decodedSlots = try container.decodeIfPresent([TimeSlot].self, forKey: .slots) {
            slots = decodedSlots
        } else {
            let firstStart = try container.decodeIfPresent(Int.self, forKey: .firstStart) ?? 420
            let firstEnd = try container.decodeIfPresent(Int.self, forKey: .firstEnd) ?? 720
            let secondStart = try container.decodeIfPresent(Int.self, forKey: .secondStart) ?? 780
            let secondEnd = try container.decodeIfPresent(Int.self, forKey: .secondEnd) ?? 1140
            slots = [
                TimeSlot(start: firstStart, end: firstEnd),
                TimeSlot(start: secondStart, end: secondEnd)
            ]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(slots, forKey: .slots)
    }

    static let defaults: [DayPlan] = [
        DayPlan.defaultDay(id: 2, name: "Monday"),
        DayPlan.defaultDay(id: 3, name: "Tuesday"),
        DayPlan.defaultDay(id: 4, name: "Wednesday"),
        DayPlan.defaultDay(id: 5, name: "Thursday"),
        DayPlan.defaultDay(id: 6, name: "Friday"),
        DayPlan.defaultDay(id: 7, name: "Saturday"),
        DayPlan.defaultDay(id: 1, name: "Sunday")
    ]

    static func englishName(for id: Int) -> String {
        switch id {
        case 1: return "Sunday"
        case 2: return "Monday"
        case 3: return "Tuesday"
        case 4: return "Wednesday"
        case 5: return "Thursday"
        case 6: return "Friday"
        case 7: return "Saturday"
        default: return "Day"
        }
    }

    private static func defaultDay(id: Int, name: String) -> DayPlan {
        DayPlan(
            id: id,
            name: name,
            enabled: true,
            slots: [
                TimeSlot(start: 420, end: 720),
                TimeSlot(start: 780, end: 1140)
            ]
        )
    }
}

@MainActor
final class SchedulerController: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published var week: [DayPlan] = DayPlan.defaults
    @Published private(set) var launchAtLogin = false
    @Published private(set) var status = "Starting…"
    @Published private(set) var statusLight: StatusLight = .checking
    @Published private(set) var nextEvent = ""

    private let cliURL = URL(fileURLWithPath: "/Applications/SelfControl.app/Contents/MacOS/selfcontrol-cli")
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var runningProcesses: [Process] = []
    private var lastAttemptKey: String?
    private var lastAttemptDate: Date?
    private var pendingAuthorizationPID: pid_t?
    private static let lastAttemptDefaultsKey = "lastAutomaticAttemptWindow"
    private static let lastAttemptDateDefaultsKey = "lastAutomaticAttemptDate"
    private static let pendingAuthorizationPIDDefaultsKey = "pendingAuthorizationPID"
    private static let authorizationRetryInterval: TimeInterval = 300
    private static let processPathBufferSize = 4096

    init() {
        if UserDefaults.standard.object(forKey: "scheduleEnabled") == nil {
            enabled = true
        } else {
            enabled = UserDefaults.standard.bool(forKey: "scheduleEnabled")
        }

        if let data = UserDefaults.standard.data(forKey: "weeklySchedule"),
           let savedWeek = try? JSONDecoder().decode([DayPlan].self, from: data),
           savedWeek.count == 7 {
            week = savedWeek.map { savedPlan in
                var plan = savedPlan
                plan.name = DayPlan.englishName(for: plan.id)
                return plan
            }
        }

        lastAttemptKey = UserDefaults.standard.string(forKey: Self.lastAttemptDefaultsKey)
        lastAttemptDate = UserDefaults.standard.object(forKey: Self.lastAttemptDateDefaultsKey) as? Date
        let savedPID = UserDefaults.standard.integer(forKey: Self.pendingAuthorizationPIDDefaultsKey)
        if savedPID > 0 {
            pendingAuthorizationPID = pid_t(savedPID)
        }

        refreshLoginItemStatus()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.evaluate(reason: "wake from sleep") }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate(reason: "timer") }
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            evaluate(reason: "startup")
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        timer?.invalidate()
    }

    func setEnabled(_ newValue: Bool) {
        enabled = newValue
        UserDefaults.standard.set(newValue, forKey: "scheduleEnabled")
        resetAttemptTracking()
        evaluate(reason: "settings changed")
    }

    func saveWeek() {
        if let data = try? JSONEncoder().encode(week) {
            UserDefaults.standard.set(data, forKey: "weeklySchedule")
        }
        resetAttemptTracking()
        evaluate(reason: "schedule changed")
    }

    func addSlot(to dayID: Int) {
        guard let index = week.firstIndex(where: { $0.id == dayID }),
              week[index].slots.count < 8 else { return }

        let previousEnd = week[index].slots.last?.end ?? 420
        let start = min(previousEnd, 1320)
        let end = min(start + 60, 1439)
        week[index].slots.append(TimeSlot(start: start, end: end))
        saveWeek()
    }

    func removeSlot(_ slotID: UUID, from dayID: Int) {
        guard let index = week.firstIndex(where: { $0.id == dayID }) else { return }
        week[index].slots.removeAll { $0.id == slotID }
        saveWeek()
    }

    func setLaunchAtLogin(_ newValue: Bool) {
        do {
            if newValue {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLoginItemStatus()
        } catch {
            refreshLoginItemStatus()
            status = "Launch at login: \(error.localizedDescription)"
            statusLight = .error
        }
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func evaluate(reason: String = "manual check", force: Bool = false) {
        refreshLoginItemStatus()
        statusLight = .checking

        guard enabled else {
            status = "Schedule disabled"
            statusLight = .warning
            nextEvent = describeNextEvent(after: Date())
            return
        }

        guard FileManager.default.isExecutableFile(atPath: cliURL.path) else {
            status = "SelfControl must be installed in /Applications"
            statusLight = .error
            nextEvent = ""
            return
        }

        let now = Date()
        guard let window = activeWindow(at: now) else {
            status = "Paused — no active block window"
            statusLight = .paused
            nextEvent = describeNextEvent(after: now)
            resetAttemptTracking()
            return
        }

        nextEvent = "Scheduled to end at \(Self.timeFormatter.string(from: window.end))"

        if selfControlIsRunning() {
            clearPendingAuthorizationPID()
            status = "SelfControl block is active"
            statusLight = .success
            return
        }

        if authorizationRequestIsOpen() {
            status = "SelfControl authorization window is open"
            statusLight = .warning
            return
        }

        if !force, lastAttemptKey == window.key {
            let elapsed = lastAttemptDate.map { now.timeIntervalSince($0) }
                ?? Self.authorizationRetryInterval
            let remaining = Self.authorizationRetryInterval - elapsed

            if remaining > 0 {
                let minutes = max(1, Int(ceil(remaining / 60)))
                status = "Authorization window is closed — retrying automatically in \(minutes) min"
                statusLight = .warning
                return
            }

            startBlock(for: window, reason: "automatic retry")
            return
        }

        startBlock(for: window, reason: reason)
    }

    private func startBlock(for window: ActiveWindow, reason: String) {
        guard let blocklistURL = Bundle.main.url(forResource: "social-media", withExtension: "selfcontrol") else {
            status = "Bundled blocklist not found"
            statusLight = .error
            return
        }

        rememberAttempt(for: window)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        let process = Process()
        process.executableURL = cliURL
        process.arguments = [
            "start",
            "--blocklist", blocklistURL.path,
            "--enddate", formatter.string(from: window.end)
        ]

        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()
        status = "Requesting SelfControl authorization…"
        statusLight = .checking

        process.terminationHandler = { [weak self, weak process] finished in
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errorText = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            Task { @MainActor in
                guard let self else { return }
                if let process {
                    self.runningProcesses.removeAll { $0 === process }
                    self.clearPendingAuthorizationPID(ifMatching: process.processIdentifier)
                }
                if finished.terminationStatus == 0 {
                    self.status = "Block started automatically"
                    self.statusLight = .success
                } else if errorText.localizedCaseInsensitiveContains("cancel") {
                    self.status = "Authorization cancelled — retrying automatically in up to 5 minutes"
                    self.statusLight = .warning
                } else {
                    self.status = errorText.isEmpty
                        ? "SelfControl failed (code \(finished.terminationStatus))"
                        : "Failed: \(errorText)"
                    self.statusLight = .error
                }
            }
        }

        do {
            try process.run()
            runningProcesses.append(process)
            rememberPendingAuthorizationPID(process.processIdentifier)
            status = "Requesting SelfControl authorization (\(reason))"
        } catch {
            status = "Could not start SelfControl: \(error.localizedDescription)"
            statusLight = .error
        }
    }

    private func selfControlIsRunning() -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = cliURL
        process.arguments = ["is-running"]
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
            process.waitUntilExit()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?
                .localizedCaseInsensitiveContains("YES") == true
        } catch {
            return false
        }
    }

    private func rememberAttempt(for window: ActiveWindow) {
        let attemptDate = Date()
        lastAttemptKey = window.key
        lastAttemptDate = attemptDate
        UserDefaults.standard.set(window.key, forKey: Self.lastAttemptDefaultsKey)
        UserDefaults.standard.set(attemptDate, forKey: Self.lastAttemptDateDefaultsKey)
    }

    private func resetAttemptTracking() {
        lastAttemptKey = nil
        lastAttemptDate = nil
        UserDefaults.standard.removeObject(forKey: Self.lastAttemptDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.lastAttemptDateDefaultsKey)
    }

    private func authorizationRequestIsOpen() -> Bool {
        runningProcesses.removeAll { !$0.isRunning }
        if runningProcesses.contains(where: { $0.isRunning }) {
            return true
        }

        guard let pid = pendingAuthorizationPID else { return false }
        var pathBuffer = [CChar](repeating: 0, count: Self.processPathBufferSize)
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        if pathLength > 0, String(cString: pathBuffer) == cliURL.path {
            return true
        }

        clearPendingAuthorizationPID()
        return false
    }

    private func rememberPendingAuthorizationPID(_ pid: pid_t) {
        pendingAuthorizationPID = pid
        UserDefaults.standard.set(Int(pid), forKey: Self.pendingAuthorizationPIDDefaultsKey)
    }

    private func clearPendingAuthorizationPID(ifMatching pid: pid_t? = nil) {
        if let pid, pendingAuthorizationPID != pid { return }
        pendingAuthorizationPID = nil
        UserDefaults.standard.removeObject(forKey: Self.pendingAuthorizationPIDDefaultsKey)
    }

    private func activeWindow(at date: Date) -> ActiveWindow? {
        let calendar = Calendar.autoupdatingCurrent
        let dayStart = calendar.startOfDay(for: date)

        guard let plan = plan(for: date), plan.enabled else { return nil }

        for (startMinute, endMinute) in validSlots(for: plan) {
            guard let start = calendar.date(byAdding: .minute, value: startMinute, to: dayStart),
                  let end = calendar.date(byAdding: .minute, value: endMinute, to: dayStart) else {
                continue
            }
            if date >= start && date < end {
                return ActiveWindow(start: start, end: end)
            }
        }
        return nil
    }

    private func describeNextEvent(after date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        let todayStart = calendar.startOfDay(for: date)
        var candidates: [(date: Date, dayName: String)] = []

        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: todayStart),
                  let plan = plan(for: day), plan.enabled else { continue }

            for (startMinute, _) in validSlots(for: plan) {
                if let start = calendar.date(byAdding: .minute, value: startMinute, to: day), start > date {
                    candidates.append((start, plan.name.lowercased()))
                }
            }
        }

        guard let next = candidates.min(by: { $0.date < $1.date }) else {
            return "No upcoming block scheduled"
        }

        if calendar.isDate(next.date, inSameDayAs: date) {
            return "Next block at \(Self.timeFormatter.string(from: next.date))"
        }
        return "Next block on \(next.dayName) at \(Self.timeFormatter.string(from: next.date))"
    }

    private func plan(for date: Date) -> DayPlan? {
        let weekday = Calendar.autoupdatingCurrent.component(.weekday, from: date)
        return week.first { $0.id == weekday }
    }

    private func validSlots(for plan: DayPlan) -> [(Int, Int)] {
        plan.slots.map { ($0.start, $0.end) }.filter { start, end in
            start >= 0 && end <= 1439 && start < end
        }
    }

    private func refreshLoginItemStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeStyle = .short
        return formatter
    }()
}

struct TimeField: View {
    @Binding var minutes: Int

    private var dateBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: minutes / 60,
                    minute: minutes % 60,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    var body: some View {
        DatePicker("", selection: dateBinding, displayedComponents: .hourAndMinute)
            .labelsHidden()
            .frame(width: 82)
    }
}

struct DayScheduleRow: View {
    @Binding var plan: DayPlan
    let addSlot: () -> Void
    let removeSlot: (UUID) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: $plan.enabled)
                .labelsHidden()
                .padding(.top, 4)

            Text(plan.name)
                .fontWeight(.medium)
                .frame(width: 78, alignment: .leading)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 7) {
                if plan.slots.isEmpty {
                    Text("No time windows")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 5)
                }

                ForEach(Array($plan.slots.enumerated()), id: \.element.id) { index, $slot in
                    HStack(spacing: 7) {
                        Text("Window \(index + 1)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                        TimeField(minutes: $slot.start)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                        TimeField(minutes: $slot.end)
                        Button {
                            removeSlot(slot.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this time window")
                    }
                }

                Button {
                    addSlot()
                } label: {
                    Label("Add time window", systemImage: "plus.circle")
                }
                .buttonStyle(.link)
                .disabled(plan.slots.count >= 8)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}

struct WeekCalendar: View {
    @Binding var week: [DayPlan]
    let addSlot: (Int) -> Void
    let removeSlot: (UUID, Int) -> Void
    let onChange: () -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach($week) { $plan in
                DayScheduleRow(
                    plan: $plan,
                    addSlot: { addSlot(plan.id) },
                    removeSlot: { slotID in removeSlot(slotID, plan.id) }
                )
                if plan.id != week.last?.id {
                    Divider()
                }
            }
        }
        .onChange(of: week) { _ in onChange() }
    }
}

struct SchedulerMenu: View {
    @ObservedObject var scheduler: SchedulerController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading) {
                    Text("SelfControl Scheduler")
                        .font(.headline)
                    Text("Weekly schedule")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Toggle("Enable schedule", isOn: Binding(
                get: { scheduler.enabled },
                set: { scheduler.setEnabled($0) }
            ))

            Toggle("Launch at login", isOn: Binding(
                get: { scheduler.launchAtLogin },
                set: { scheduler.setLaunchAtLogin($0) }
            ))

            GroupBox("Week") {
                ScrollView {
                    WeekCalendar(
                        week: $scheduler.week,
                        addSlot: { scheduler.addSlot(to: $0) },
                        removeSlot: { scheduler.removeSlot($0, from: $1) },
                        onChange: { scheduler.saveWeek() }
                    )
                }
                .padding(8)
                .frame(height: 420)
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(scheduler.statusLight.color)
                    .frame(width: 10, height: 10)
                    .shadow(color: scheduler.statusLight.color.opacity(0.55), radius: 3)
                    .accessibilityLabel(scheduler.statusLight.accessibilityLabel)
                Text(scheduler.status)
                    .font(.callout)
            }
            if !scheduler.nextEvent.isEmpty {
                Text(scheduler.nextEvent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Check Now") {
                    scheduler.evaluate(reason: "manual check", force: true)
                }
                Button("Login Item Settings") {
                    scheduler.openLoginItemSettings()
                }
            }

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(16)
        .frame(width: 650)
    }
}

@main
struct SelfControlSchedulerApp: App {
    @StateObject private var scheduler = SchedulerController()

    var body: some Scene {
        MenuBarExtra("SelfControl Scheduler", systemImage: "suit.spade.fill") {
            SchedulerMenu(scheduler: scheduler)
        }
        .menuBarExtraStyle(.window)
    }
}
