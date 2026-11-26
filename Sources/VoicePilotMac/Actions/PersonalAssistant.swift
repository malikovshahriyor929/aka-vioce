import AppKit
import EventKit
import Foundation

/// The everyday things people ask Siri for: timers, alarms, reminders, the
/// calendar, finding a file, the time. All on this Mac, no account needed.
enum AssistantAction: Equatable, Sendable {
    case timer(seconds: Int, label: String)
    case alarm(hour: Int, minute: Int, label: String)
    case cancelTimers
    case timerStatus
    case reminder(title: String, due: Date?)
    case calendarList(day: Date)
    case calendarAdd(title: String, start: Date, minutes: Int)
    case findFile(FileQuery)
    case tellTime
    case tellDate

    struct FileQuery: Equatable, Sendable {
        var name: String
        var type: String
        var when: String
        var folder: String
    }

    var summary: String {
        switch self {
        case .timer(let seconds, _): "timer \(seconds)s"
        case .alarm(let hour, let minute, _): String(format: "alarm %02d:%02d", hour, minute)
        case .cancelTimers: "cancel timers"
        case .timerStatus: "timer status"
        case .reminder(let title, _): "reminder \(title)"
        case .calendarList: "calendar"
        case .calendarAdd(let title, _, _): "event \(title)"
        case .findFile(let query): "find file \(query.name) \(query.type)"
        case .tellTime: "time"
        case .tellDate: "date"
        }
    }

    /// Steps the AI plans: "timer" 600 / "at 07:30" / "cancel" / "status",
    /// "reminder" title|2026-11-27T17:00, "calendar" list|2026-11-27 or
    /// add|title|2026-11-27T15:00|60, "findFile" name|type|when|folder.
    static func from(_ step: ActionPlanStep) -> AssistantAction? {
        let value = step.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        switch step.kind {
        case .timer:
            let lowered = value.lowercased()
            if lowered == "cancel" || lowered == "stop" { return .cancelTimers }
            if lowered == "status" { return .timerStatus }
            if lowered.hasPrefix("at "), let time = AssistantParser.clockTime(in: lowered) {
                return .alarm(hour: time.hour, minute: time.minute, label: parts.count > 1 ? parts[1] : "")
            }
            if let seconds = Int(parts[0]) ?? AssistantParser.duration(in: parts[0]), seconds > 0, seconds <= 86_400 {
                return .timer(seconds: seconds, label: parts.count > 1 ? parts[1] : "")
            }
            return nil
        case .reminder:
            guard let title = parts.first, !title.isEmpty else { return nil }
            return .reminder(title: title, due: parts.count > 1 ? AssistantParser.isoDate(parts[1]) : nil)
        case .calendar:
            guard let mode = parts.first?.lowercased() else { return nil }
            if mode == "list" {
                return .calendarList(day: parts.count > 1 ? (AssistantParser.isoDate(parts[1]) ?? Date()) : Date())
            }
            if mode == "add", parts.count >= 3, !parts[1].isEmpty, let start = AssistantParser.isoDate(parts[2]) {
                let minutes = parts.count > 3 ? Int(parts[3]) ?? 60 : 60
                return .calendarAdd(title: parts[1], start: start, minutes: max(5, min(minutes, 24 * 60)))
            }
            return nil
        case .findFile:
            func part(_ index: Int) -> String { parts.count > index ? parts[index] : "" }
            let query = FileQuery(name: part(0), type: part(1).lowercased(), when: part(2).lowercased(), folder: part(3))
            guard !query.name.isEmpty || !["", "any"].contains(query.type) || !["", "any"].contains(query.when) else { return nil }
            return .findFile(query)
        default:
            return nil
        }
    }
}

@MainActor
final class PersonalAssistant {
    static let shared = PersonalAssistant()

    /// Says something out loud when a timer goes off.
    var onAnnounce: ((String) -> Void)?

    private struct RunningTimer {
        let id = UUID()
        let label: String
        let fireDate: Date
        let isAlarm: Bool
        let task: Task<Void, Never>
    }

    private var timers: [RunningTimer] = []
    private let store = EKEventStore()

    func perform(_ action: AssistantAction) async -> CommandResult {
        switch action {
        case .timer(let seconds, let label):
            return startTimer(fireDate: Date().addingTimeInterval(TimeInterval(seconds)), label: label, isAlarm: false,
                              confirmation: "Timer set for \(Self.spokenDuration(seconds)).")
        case .alarm(let hour, let minute, let label):
            let fire = Self.nextDate(hour: hour, minute: minute)
            return startTimer(fireDate: fire, label: label, isAlarm: true,
                              confirmation: "Alarm set for \(Self.timeFormatter.string(from: fire))\(Calendar.current.isDateInToday(fire) ? "" : " tomorrow").")
        case .cancelTimers:
            guard !timers.isEmpty else { return .ok("There are no timers running.") }
            let count = timers.count
            timers.forEach { $0.task.cancel() }
            timers.removeAll()
            return .ok(count == 1 ? "Timer cancelled." : "Cancelled \(count) timers.")
        case .timerStatus:
            guard let next = timers.min(by: { $0.fireDate < $1.fireDate }) else { return .ok("There are no timers running.") }
            let left = Int(next.fireDate.timeIntervalSinceNow.rounded())
            return .ok(next.isAlarm
                ? "Your alarm goes off at \(Self.timeFormatter.string(from: next.fireDate))."
                : "\(Self.spokenDuration(max(1, left))) left\(next.label.isEmpty ? "" : " on your \(next.label) timer").")
        case .reminder(let title, let due):
            return await addReminder(title: title, due: due)
        case .calendarList(let day):
            return await listEvents(on: day)
        case .calendarAdd(let title, let start, let minutes):
            return await addEvent(title: title, start: start, minutes: minutes)
        case .findFile(let query):
            return await findAndOpen(query)
        case .tellTime:
            return .ok("It's \(Self.timeFormatter.string(from: Date())).")
        case .tellDate:
            let formatter = DateFormatter()
            formatter.dateFormat = "EEEE, d MMMM yyyy"
            return .ok("Today is \(formatter.string(from: Date())).")
        }
    }

    // MARK: - Timers and alarms

    private func startTimer(fireDate: Date, label: String, isAlarm: Bool, confirmation: String) -> CommandResult {
        let delay = max(1, fireDate.timeIntervalSinceNow)
        var id: UUID?
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.timers.removeAll { $0.id == id }
            self.ring(label: label, isAlarm: isAlarm)
        }
        let timer = RunningTimer(label: label, fireDate: fireDate, isAlarm: isAlarm, task: task)
        id = timer.id
        timers.append(timer)
        SpeechLogStore.shared.append("Assistant: \(isAlarm ? "alarm" : "timer") set for \(fireDate)")
        return .ok(confirmation)
    }

    private func ring(label: String, isAlarm: Bool) {
        let sound = NSSound(named: "Glass")
        Task { @MainActor in
            for _ in 0..<3 {
                sound?.stop()
                sound?.play()
                try? await Task.sleep(for: .milliseconds(900))
            }
            let what = isAlarm ? "alarm" : "timer"
            onAnnounce?(label.isEmpty ? "Your \(what) is done." : "Your \(label) \(what) is done.")
        }
    }

    // MARK: - Reminders and calendar

    private func addReminder(title: String, due: Date?) async -> CommandResult {
        guard await requestAccess(to: .reminder) else {
            return .failed("I need access to Reminders. Allow VoicePilot in System Settings → Privacy & Security → Reminders.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = store.defaultCalendarForNewReminders()
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        do {
            try store.save(reminder, commit: true)
        } catch {
            return .failed("I couldn't save the reminder: \(error.localizedDescription)")
        }
        guard let due else { return .ok("I'll remind you to \(title).") }
        return .ok("I'll remind you to \(title) \(Self.spokenWhen(due)).")
    }

    private func listEvents(on day: Date) async -> CommandResult {
        guard await requestAccess(to: .event) else {
            return .failed("I need access to your calendar. Allow VoicePilot in System Settings → Privacy & Security → Calendars.")
        }
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        let dayName = Calendar.current.isDateInToday(day) ? "today" : Calendar.current.isDateInTomorrow(day) ? "tomorrow" : Self.dayFormatter.string(from: day)
        guard !events.isEmpty else { return .ok("Nothing on your calendar \(dayName).") }
        let items = events.prefix(6).map { event -> String in
            let title = event.title?.isEmpty == false ? event.title! : "an event"
            return event.isAllDay ? "\(title), all day" : "\(title) at \(Self.timeFormatter.string(from: event.startDate))"
        }
        let more = events.count > 6 ? ", and \(events.count - 6) more" : ""
        let count = events.count == 1 ? "one event" : "\(events.count) events"
        return .ok("You have \(count) \(dayName): \(items.joined(separator: "; "))\(more).")
    }

    private func addEvent(title: String, start: Date, minutes: Int) async -> CommandResult {
        guard await requestAccess(to: .event) else {
            return .failed("I need access to your calendar. Allow VoicePilot in System Settings → Privacy & Security → Calendars.")
        }
        guard let calendar = store.defaultCalendarForNewEvents else {
            return .failed("There is no calendar to add events to. Open Calendar once to set one up.")
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(minutes * 60))
        event.calendar = calendar
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            return .failed("I couldn't add the event: \(error.localizedDescription)")
        }
        return .ok("Added \(title) \(Self.spokenWhen(start)).")
    }

    private func requestAccess(to type: EKEntityType) async -> Bool {
        let status = EKEventStore.authorizationStatus(for: type)
        if status == .fullAccess { return true }
        if status == .denied || status == .restricted { return false }
        do {
            return type == .reminder
                ? try await store.requestFullAccessToReminders()
                : try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    // MARK: - Files

    private func findAndOpen(_ query: AssistantAction.FileQuery) async -> CommandResult {
        let matches = await FileFinder.search(query)
        guard let best = matches.first else {
            return .failed("I couldn't find a matching file\(query.name.isEmpty ? "" : " for \(query.name)").")
        }
        NSWorkspace.shared.open(best)
        let folder = best.deletingLastPathComponent().lastPathComponent
        let others = matches.count > 1 ? " I found \(matches.count) matches and opened the newest." : ""
        return .ok("Opened \(best.lastPathComponent) from \(folder).\(others)")
    }

    // MARK: - Speaking times

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, d MMMM"
        return formatter
    }()

    static func spokenDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let rest = seconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        if minutes > 0 { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
        if rest > 0, hours == 0 { parts.append(rest == 1 ? "1 second" : "\(rest) seconds") }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }

    static func spokenWhen(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = timeFormatter.string(from: date)
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(time)" }
        return "on \(dayFormatter.string(from: date)) at \(time)"
    }

    /// The next time the clock shows hour:minute (today or tomorrow).
    static func nextDate(hour: Int, minute: Int, after now: Date = Date()) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        let today = calendar.date(from: components) ?? now
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }
}

/// Spotlight search over the user's own folders.
enum FileFinder {
    static func search(_ query: AssistantAction.FileQuery, now: Date = Date()) async -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folder: URL
        switch query.folder.lowercased() {
        case "downloads", "yuklamalar", "загрузки": folder = home.appendingPathComponent("Downloads")
        case "desktop", "ish stoli", "рабочий стол": folder = home.appendingPathComponent("Desktop")
        case "documents", "hujjatlar", "документы": folder = home.appendingPathComponent("Documents")
        default: folder = home
        }
        let expression = mdfindQuery(query, now: now)
        guard !expression.isEmpty else { return [] }
        let output = await run("/usr/bin/mdfind", ["-onlyin", folder.path, expression])
        let urls = output.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter { url in
            let path = url.path
            return !path.contains("/Library/") && !path.contains("/.") && !path.hasSuffix(".app")
        }
        return urls.sorted { modified($0) > modified($1) }.prefix(20).map { $0 }
    }

    static func mdfindQuery(_ query: AssistantAction.FileQuery, now: Date) -> String {
        var clauses: [String] = []
        let words = query.name.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= 2 && !["the", "my", "file", "files", "fayl", "faylni", "файл"].contains($0) }
        for word in words.prefix(4) {
            clauses.append("kMDItemDisplayName == \"*\(word)*\"cd")
        }
        let types: [String: [String]] = [
            "pdf": ["com.adobe.pdf"],
            "image": ["public.image"], "photo": ["public.image"], "picture": ["public.image"],
            "document": ["com.microsoft.word.doc", "org.openxmlformats.wordprocessingml.document", "com.apple.iwork.pages.sffpages", "public.rtf", "public.plain-text"],
            "presentation": ["public.presentation"], "slides": ["public.presentation"],
            "spreadsheet": ["public.spreadsheet"], "excel": ["public.spreadsheet"],
            "video": ["public.movie"], "audio": ["public.audio"], "music": ["public.audio"]
        ]
        if let trees = types[query.type] {
            clauses.append("(" + trees.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ") + ")")
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let range: (Date, Date)?
        switch query.when {
        case "today": range = (today, now.addingTimeInterval(60))
        case "yesterday": range = (calendar.date(byAdding: .day, value: -1, to: today) ?? today, today)
        case "week": range = (calendar.date(byAdding: .day, value: -7, to: today) ?? today, now.addingTimeInterval(60))
        case "month": range = (calendar.date(byAdding: .month, value: -1, to: today) ?? today, now.addingTimeInterval(60))
        default: range = nil
        }
        if let (start, end) = range {
            let iso = ISO8601DateFormatter()
            let from = "$time.iso(\(iso.string(from: start)))"
            let to = "$time.iso(\(iso.string(from: end)))"
            clauses.append("((kMDItemDateAdded >= \(from) && kMDItemDateAdded < \(to)) || (kMDItemFSContentChangeDate >= \(from) && kMDItemFSContentChangeDate < \(to)))")
        }
        // Only real files, never folders or apps.
        if !clauses.isEmpty { clauses.append("kMDItemContentType != \"public.folder\"") }
        return clauses.joined(separator: " && ")
    }

    private static func modified(_ url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
        return max(values?.addedToDirectoryDate ?? .distantPast, values?.contentModificationDate ?? .distantPast)
    }

    private static func run(_ path: String, _ arguments: [String]) async -> String {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: "")
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
                if process.isRunning { process.terminate() }
            }
        }
    }
}

/// Recognises everyday requests directly, without the AI: "set a timer for
/// 10 minutes", "wake me at 7", "what's on my calendar today", "soat necha".
enum AssistantParser {
    static func parse(_ rawText: String, now: Date = Date()) -> AssistantAction? {
        // Lowercase only: keep "7:30" and Cyrillic letters (й) as they are.
        let text = " " + rawText.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʻ", with: "'")
            .replacingOccurrences(of: #"[^\p{L}\p{N}':. ]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\.(\s|$)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces) + " "
        func has(_ words: [String]) -> Bool { words.contains(where: text.contains) }

        // Timers.
        if has([" timer", " taymer", " таймер"]) {
            if has([" cancel", " stop", " delete", " turn off", " o'chir", " bekor", " to'xtat", " отмени", " выключи", " останови"]) {
                return .cancelTimers
            }
            if has([" how much", " how long", " left", " qancha", " qoldi", " сколько", " осталось"]) {
                return .timerStatus
            }
            if let seconds = duration(in: text), seconds > 0, seconds <= 86_400 {
                return .timer(seconds: seconds, label: "")
            }
        }
        if has([" how much time is left", " time left", " qancha vaqt qoldi", " сколько осталось"]) {
            return .timerStatus
        }

        // Alarms.
        if has([" alarm", " wake me", " budilnik", " uyg'ot", " будильник", " разбуди"]),
           !has([" cancel", " o'chir", " отмени"]),
           let time = clockTime(in: text) {
            return .alarm(hour: time.hour, minute: time.minute, label: "")
        }

        // The time and the date.
        if has([" what time is it", " what's the time", " whats the time", " soat necha", " который час", " сколько времени"]) {
            return .tellTime
        }
        if has([" what's the date", " whats the date", " what day is it", " today's date", " todays date", " what is the date",
                " bugun nechanchi", " bugun qaysi kun", " какое сегодня число", " какой сегодня день"]) {
            return .tellDate
        }

        // The calendar.
        let asksCalendar = has([" calendar", " my schedule", " my plans", " any meetings", " my meetings", " my events",
                                " rejalarim", " rejam", " kalendar", " uchrashuvlarim", " планы", " календар", " встречи"])
            || text.range(of: #" what do i have( on| this| next| today| tomorrow| planned| scheduled)?\s*$"#, options: .regularExpression) != nil
            || text.range(of: #" what do i have (on|this|next|today|tomorrow|planned|scheduled) "#, options: .regularExpression) != nil
        let addsEvent = has([" add ", " put ", " create ", " schedule ", " book ", " set up ", " qo'sh", " yozib qo'y", " добавь", " создай", " запиши"])
        // "Open Calendar" / "kalendarni och" opens the app instead.
        let opensApp = text.hasPrefix(" open ") || text.hasPrefix(" launch ") || text.hasPrefix(" открой ")
            || text.hasSuffix(" och ") || has([" ochib ber", " запусти"])
        if asksCalendar, !addsEvent, !opensApp {
            let day: Date
            if has([" tomorrow", " ertaga", " завтра"]) {
                day = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
            } else if has([" today", " bugun", " сегодня"]) {
                day = now
            } else if let found = detectedDate(in: rawText) {
                day = found.date
            } else {
                day = now
            }
            return .calendarList(day: day)
        }
        // "Put lunch with Sara on my calendar tomorrow at 1pm for an hour."
        if asksCalendar, addsEvent, let found = detectedDate(in: rawText), found.date > now {
            var title = text
            for phrase in [" on my calendar", " to my calendar", " in my calendar", " my calendar", " calendar",
                           " add ", " put ", " create ", " schedule ", " book ", " set up ", " please ",
                           " an event ", " a meeting ", " an appointment "] {
                title = title.replacingOccurrences(of: phrase, with: " ")
            }
            title = title.replacingOccurrences(of: found.phrase.lowercased(), with: " ")
            var minutes = 60
            if let range = title.range(of: #" for (an?|one|two|half an|\d+) (hours?|minutes?|mins?)"#, options: .regularExpression) {
                minutes = max(5, (duration(in: String(title[range])) ?? 3_600) / 60)
                title.removeSubrange(range)
            }
            title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty {
                return .calendarAdd(title: title.prefix(1).uppercased() + title.dropFirst(), start: found.date, minutes: minutes)
            }
        }

        // Reminders in English ("remind me to call mom at 5 pm").
        if text.hasPrefix(" remind me ") {
            var rest = String(text.dropFirst(" remind me ".count))
            for lead in ["to ", "that "] where rest.hasPrefix(lead) { rest = String(rest.dropFirst(lead.count)) }
            if let relative = relativeDate(in: " " + rest, now: now) {
                let title = rest.replacingOccurrences(of: relative.phrase.trimmingCharacters(in: .whitespaces), with: "")
                    .trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? nil : .reminder(title: title, due: relative.date)
            }
            if let found = detectedDate(in: rawText), found.date > now {
                let title = rest.replacingOccurrences(of: found.phrase.lowercased(), with: "")
                    .replacingOccurrences(of: #"\s+(to|at|on)\s*$"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? nil : .reminder(title: title, due: found.date)
            }
            let title = rest.trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : .reminder(title: title, due: nil)
        }
        return nil
    }

    // MARK: - Pieces

    private static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty five": 45, "sixty": 60, "half an": 0.5, "half a": 0.5,
        "bir": 1, "ikki": 2, "uch": 3, "to'rt": 4, "besh": 5, "olti": 6, "yetti": 7, "sakkiz": 8, "to'qqiz": 9, "o'n": 10,
        "o'n besh": 15, "yigirma": 20, "o'ttiz": 30, "qirq": 40,
        "одну": 1, "один": 1, "две": 2, "два": 2, "три": 3, "пять": 5, "десять": 10, "пятнадцать": 15, "двадцать": 20, "тридцать": 30
    ]

    /// "10 minutes", "1 hour 30 minutes", "half an hour", "o'n daqiqa" → seconds.
    static func duration(in text: String) -> Int? {
        let units: [(pattern: String, seconds: Double)] = [
            ("hours?|hrs?|soat|час(?:а|ов)?", 3600),
            ("minutes?|mins?|daqiqa|minut|минут(?:а|ы|у)?", 60),
            ("seconds?|secs?|soniya|sekund|секунд(?:а|ы|у)?", 1)
        ]
        let numbers = numberWords.keys.sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        var total = 0.0
        for unit in units {
            let pattern = "(\\d+(?:[.,]\\d+)?|\(numbers))[\\s-]*(?:\(unit.pattern))(?:\\w*)"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let numberRange = Range(match.range(at: 1), in: text) else { continue }
                let token = String(text[numberRange]).replacingOccurrences(of: ",", with: ".")
                let value = Double(token) ?? numberWords[token] ?? 0
                total += value * unit.seconds
            }
        }
        return total > 0 ? Int(total.rounded()) : nil
    }

    /// "7", "7:30", "7.30 am", "19:00", "soat 7 da" → hour and minute.
    static func clockTime(in text: String) -> (hour: Int, minute: Int)? {
        let pattern = #"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a m|p m)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let hourRange = Range(match.range(at: 1), in: text), var hour = Int(text[hourRange]) else { continue }
            let minute = Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) } ?? 0
            let meridiem = Range(match.range(at: 3), in: text).map { String(text[$0]).replacingOccurrences(of: " ", with: "") }
            if meridiem == "pm", hour < 12 { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
            guard (0...23).contains(hour), (0...59).contains(minute) else { continue }
            return (hour, minute)
        }
        return nil
    }

    /// "in 20 minutes", "in an hour" → that time from now.
    static func relativeDate(in text: String, now: Date) -> (date: Date, phrase: String)? {
        guard let range = text.range(of: #" in (\d+|a|an|one|two|three|five|ten|fifteen|twenty|thirty|half an) (minutes?|mins?|hours?|hrs?)"#, options: .regularExpression),
              let seconds = duration(in: String(text[range])) else { return nil }
        return (now.addingTimeInterval(TimeInterval(seconds)), String(text[range]))
    }

    /// Dates like "tomorrow at 5 pm" or "Friday at 9", found by Foundation.
    static func detectedDate(in text: String) -> (date: Date, phrase: String)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let date = match.date, let range = Range(match.range, in: text) else { return nil }
        return (date, String(text[range]))
    }

    /// "2026-11-27T17:00", "2026-11-27 17:00", "2026-11-27".
    static func isoDate(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return ISO8601DateFormatter().date(from: trimmed)
    }
}
