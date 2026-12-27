import XCTest

final class AgendaTests: XCTestCase {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let course = Lesson(
    key: "c1", title: "英语", room: "A", exam: false, start: 1_800_003_600, end: 1_800_007_200,
    minutes: 15)
  let exam = Lesson(
    key: "e1", title: "数学", room: "B", exam: true, start: 1_800_003_900, end: 1_800_005_400,
    minutes: 30)
  func agenda(_ events: [Lesson]) -> Agenda {
    Agenda(
      sourceId: "device", revision: 3, timeZone: "Asia/Shanghai", termId: "2026",
      monday: 1_799_900_000, events: events)
  }
  func testPriorityAndSuppression() {
    let a = agenda([course, exam])
    XCTAssertEqual(a.priority(now), [exam])
    XCTAssertEqual(Options().alerts(for: a, now: now).count, 1)
    XCTAssertEqual(a.day(now).count, 2)
  }
  func testMissingEnd() {
    var e = exam
    e.end = nil
    XCTAssertTrue(e.overlaps(course))
  }
  func testRevisionAndSource() throws {
    let a = agenda([course])
    try a.validate(source: "device", previous: a)
    var newer = a
    newer.revision += 1
    XCTAssertThrowsError(try a.validate(source: "device", previous: newer))
    XCTAssertThrowsError(try a.validate(source: "wrong", previous: a))
    XCTAssertThrowsError(try agenda([course, course]).validate(source: "device", previous: a))
  }
  func testReschedule() {
    var o = Options()
    o.overrides[exam.key] = "60,30"
    let b = Lesson(key: "e2", title: "数学", room: "C", exam: true, start: 1_800_089_000, minutes: 5)
    o.migrate(agenda([exam]), agenda([b]))
    XCTAssertEqual(o.overrides[b.key], "60,30")
    XCTAssertNil(o.overrides[exam.key])
  }
  func testAmbiguous() {
    var o = Options()
    o.overrides[exam.key] = "60"
    let list = ["e2", "e3"].map {
      Lesson(key: $0, title: "数学", room: "D", exam: true, start: 1_800_089_000, minutes: 5)
    }
    o.migrate(agenda([exam]), agenda(list))
    XCTAssertEqual(o.pending.count, 2)
    XCTAssertTrue(o.overrides.isEmpty)
  }
  func testRepeatAndQuiet() {
    var o = Options()
    o.courseDefault = "20,10,10"
    let a = agenda([course])
    XCTAssertEqual(o.alerts(for: a, now: now).count, 2)
    o.quiet = true
    o.from = 1200
    o.until = 480
    let midnight = a.calendar.startOfDay(for: now)
    XCTAssertTrue(o.muted(midnight, a.calendar))
    XCTAssertFalse(o.muted(midnight.addingTimeInterval(43200), a.calendar))
  }
}

extension AgendaTests {
  func testAndroidFixture() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let a = try JSONDecoder().decode(
      Agenda.self, from: Data(contentsOf: root.appendingPathComponent("docs/sync/snapshot.json")))
    try a.validate(source: a.sourceId, previous: Agenda())
    XCTAssertEqual(a.format(a.events[0].date), "10:00")
    XCTAssertTrue(a.conflict(a.events[0]))
    XCTAssertEqual(a.week(a.events[0].date), 1)
  }
}
