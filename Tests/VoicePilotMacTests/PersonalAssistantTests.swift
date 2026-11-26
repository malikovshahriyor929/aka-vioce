import XCTest
@testable import VoicePilotMac

@MainActor
final class PersonalAssistantTests: XCTestCase {
    private let now: Date = {
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 26; components.hour = 21; components.minute = 50
        return Calendar.current.date(from: components)!
    }()

    func testTimers() {
        XCTAssertEqual(AssistantParser.parse("set a timer for 10 minutes"), .timer(seconds: 600, label: ""))
        XCTAssertEqual(AssistantParser.parse("timer 1 hour 30 minutes"), .timer(seconds: 5_400, label: ""))
        XCTAssertEqual(AssistantParser.parse("start a five minute timer"), .timer(seconds: 300, label: ""))
        XCTAssertEqual(AssistantParser.parse("set a timer for half an hour"), .timer(seconds: 1_800, label: ""))
        XCTAssertEqual(AssistantParser.parse("10 daqiqaga taymer qo'y"), .timer(seconds: 600, label: ""))
        XCTAssertEqual(AssistantParser.parse("таймер на 5 минут"), .timer(seconds: 300, label: ""))
        XCTAssertEqual(AssistantParser.parse("cancel the timer"), .cancelTimers)
        XCTAssertEqual(AssistantParser.parse("how much time is left on the timer"), .timerStatus)
        XCTAssertNil(AssistantParser.parse("open Spotify"))
    }

    func testAlarmsTimeAndDate() {
        XCTAssertEqual(AssistantParser.parse("wake me up at 7:30 am"), .alarm(hour: 7, minute: 30, label: ""))
        XCTAssertEqual(AssistantParser.parse("set an alarm for 6 pm"), .alarm(hour: 18, minute: 0, label: ""))
        XCTAssertEqual(AssistantParser.parse("soat 7 da uyg'ot"), .alarm(hour: 7, minute: 0, label: ""))
        XCTAssertEqual(AssistantParser.parse("What time is it?"), .tellTime)
        XCTAssertEqual(AssistantParser.parse("soat necha"), .tellTime)
        XCTAssertEqual(AssistantParser.parse("what's the date today"), .tellDate)
        let alarm = PersonalAssistant.nextDate(hour: 7, minute: 0, after: now)
        XCTAssertTrue(Calendar.current.isDate(alarm, inSameDayAs: now.addingTimeInterval(86_400)))
    }

    func testCalendarAndReminders() {
        XCTAssertEqual(AssistantParser.parse("what's on my calendar today", now: now), .calendarList(day: now))
        if case .calendarList(let day) = AssistantParser.parse("ertaga rejalarim nima", now: now) {
            XCTAssertTrue(Calendar.current.isDate(day, inSameDayAs: now.addingTimeInterval(86_400)))
        } else {
            XCTFail("expected tomorrow's calendar")
        }
        XCTAssertEqual(AssistantParser.parse("remind me to call mom in 20 minutes", now: now), .reminder(title: "call mom", due: now.addingTimeInterval(1_200)))
        if case .reminder(let title, let due) = AssistantParser.parse("remind me to buy milk tomorrow at 5 pm", now: now) {
            XCTAssertEqual(title, "buy milk")
            XCTAssertEqual(due.map { Calendar.current.component(.hour, from: $0) }, 17)
        } else {
            XCTFail("expected a reminder")
        }
    }

    func testStepsFromTheAI() {
        XCTAssertEqual(AssistantAction.from(ActionPlanStep(kind: .timer, value: "600")), .timer(seconds: 600, label: ""))
        XCTAssertEqual(AssistantAction.from(ActionPlanStep(kind: .timer, value: "at 07:30")), .alarm(hour: 7, minute: 30, label: ""))
        XCTAssertEqual(AssistantAction.from(ActionPlanStep(kind: .timer, value: "status")), .timerStatus)
        if case .reminder(let title, let due) = AssistantAction.from(ActionPlanStep(kind: .reminder, value: "Call Ali|2026-11-27T09:00")) {
            XCTAssertEqual(title, "Call Ali")
            XCTAssertEqual(due.map { Calendar.current.component(.hour, from: $0) }, 9)
        } else {
            XCTFail("expected a reminder")
        }
        if case .calendarAdd(let title, _, let minutes) = AssistantAction.from(ActionPlanStep(kind: .calendar, value: "add|Lunch with Ali|2026-11-27T13:00|90")) {
            XCTAssertEqual(title, "Lunch with Ali")
            XCTAssertEqual(minutes, 90)
        } else {
            XCTFail("expected an event")
        }
        XCTAssertEqual(AssistantAction.from(ActionPlanStep(kind: .findFile, value: "|pdf|yesterday|Downloads")),
                       .findFile(.init(name: "", type: "pdf", when: "yesterday", folder: "Downloads")))
        XCTAssertNil(AssistantAction.from(ActionPlanStep(kind: .findFile, value: "|any|any|any")))
        XCTAssertNil(AssistantAction.from(ActionPlanStep(kind: .timer, value: "soon")))
    }

    func testSpotlightQuery() {
        let query = FileFinder.mdfindQuery(.init(name: "my resume", type: "pdf", when: "yesterday", folder: "any"), now: now)
        XCTAssertTrue(query.contains("kMDItemDisplayName == \"*resume*\"cd"))
        XCTAssertFalse(query.contains("*my*"))
        XCTAssertTrue(query.contains("com.adobe.pdf"))
        XCTAssertTrue(query.contains("kMDItemDateAdded >= $time.iso("))
        XCTAssertEqual(PersonalAssistant.spokenDuration(5_400), "1 hour 30 minutes")
        XCTAssertEqual(PersonalAssistant.spokenDuration(45), "45 seconds")
    }
}
