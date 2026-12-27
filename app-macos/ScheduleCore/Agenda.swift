import Foundation
import SwiftData
import SwiftUI

struct Lesson: Codable, Identifiable, Hashable {
  let key, title, room: String
  let exam: Bool
  let start: Int64
  var end: Int64?
  var minutes: Int
  var teacher, seat, term, slot, weeks: String?
  var id: String { "\(key):\(start)" }
  var date: Date { Date(timeIntervalSince1970: Double(start)) }
  var finish: Date { Date(timeIntervalSince1970: Double(end ?? start + 1)) }
  var details: String {
    [room, teacher ?? "", seat.flatMap { $0.isEmpty ? nil : "座位 " + $0 } ?? ""].filter {
      !$0.isEmpty
    }.joined(separator: " · ")
  }
  func overlaps(_ other: Lesson) -> Bool {
    start < (other.end ?? other.start + 1) && other.start < (end ?? start + 1)
  }
}

struct Agenda: Codable {
  var version = 1
  var sourceId = ""
  var revision: Int64 = 0
  var timeZone = TimeZone.current.identifier
  var termId = ""
  var monday: Int64 = 0
  var tomorrow = -1
  var events: [Lesson] = []
  var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: timeZone) ?? .current
    c.firstWeekday = 2
    return c
  }
  func format(_ d: Date, _ pattern: String = "HH:mm") -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.timeZone = calendar.timeZone
    f.dateFormat = pattern
    return f.string(from: d)
  }
  func week(_ date: Date) -> Int {
    let days =
      calendar.dateComponents(
        [.day], from: Date(timeIntervalSince1970: Double(monday)),
        to: calendar.startOfDay(for: date)
      ).day ?? 0
    return Int(floor(Double(days) / 7)) + 1
  }
  func day(_ date: Date) -> [Lesson] {
    let range = calendar.dateInterval(of: .day, for: date)!
    return events.filter { range.contains($0.date) && $0.date < range.end }.sorted {
      $0.start < $1.start
    }
  }
  func conflict(_ event: Lesson) -> Bool {
    events.contains { $0.exam != event.exam && event.overlaps($0) }
  }
  func priority(_ date: Date) -> [Lesson] {
    day(date).filter { $0.finish > date && ($0.exam || !conflict($0)) }
  }
  func state(_ now: Date) -> String {
    let list = day(now)
    guard let next = priority(now).first else { return list.isEmpty ? "全天无课" : "今日结束" }
    if next.date <= now { return "上课中" }
    return list.contains { $0.finish <= now } ? "课间" : "课前"
  }
  func validate(source: String, previous: Agenda) throws {
    guard version == 1, sourceId == source, !source.isEmpty,
      TimeZone(identifier: timeZone) != nil, !termId.isEmpty, monday > 0,
      revision > 0, previous.sourceId != source || revision >= previous.revision,
      events.count <= 20000, Set(events.map(\.id)).count == events.count,
      events.allSatisfy({
        !$0.title.isEmpty && !$0.key.isEmpty && $0.start > 0 && $0.start < 4_102_444_800
          && ($0.exam || $0.end != nil) && ($0.end ?? $0.start + 1) > $0.start
          && ($0.end ?? $0.start) < 4_102_444_800 && (-1...525600).contains($0.minutes)
      })
    else { throw CocoaError(.fileReadCorruptFile) }
  }
}

let states = ["课前", "上课中", "课间", "今日结束", "全天无课"]
let fields = ["图标", "名称", "教室", "教师", "开始", "结束", "倒计时", "周次", "星期", "节次", "文字"]
struct Options: Codable {
  var menus = [
    "课前": ["图标", "名称", "倒计时"], "上课中": ["图标", "名称", "倒计时"], "课间": ["名称", "教室", "倒计时"],
    "今日结束": ["图标", "文字"], "全天无课": ["图标", "文字"],
  ]
  var custom = ["今日结束": "今日课程已结束", "全天无课": "今日无课"]
  var widgetFields = Set(["教室", "开始", "结束"])
  var weekends = true
  var past = true
  var palette = 0
  var overrides: [String: String] = [:]
  var quiet = false
  var from = 1320
  var until = 420
  var daily = -1
  var tomorrow: Int?
  var changes = false
  var starts = false
  var ends = false
  var template = "{名称} · {时间} · {地点}"
  var examDefault: String?
  var courseDefault: String?
  var pending: [String: String] = [:]
  func color(_ e: Lesson) -> Color {
    if e.exam { return .red }
    let colors: [Color] = [.teal, .indigo, .orange, .blue, .purple, .green]
    return palette == 0
      ? colors[e.title.utf8.reduce(0) { $0 + Int($1) } % colors.count] : colors[palette - 1]
  }
  func menu(_ a: Agenda, _ now: Date, preview: String? = nil) -> String {
    let state = preview ?? a.state(now)
    let e =
      preview == nil
      ? a.priority(now).first
      : (state == "全天无课" || state == "今日结束"
        ? nil
        : Lesson(
          key: "demo", title: "高等数学", room: "A302", exam: false,
          start: Int64(now.timeIntervalSince1970) + 1200,
          end: Int64(now.timeIntervalSince1970) + 3600, minutes: 15, teacher: "张老师", slot: "3–4"))
    let parts = (menus[state] ?? []).map { field -> String in
      switch field {
      case "图标": return e?.exam == true ? "✎" : "▦"
      case "文字": return custom[state] ?? ""
      case "星期": return a.format(now, "EEE")
      case "周次": return a.monday == 0 ? "" : "第\(a.week(now))周"
      default: break
      }
      guard let e else { return "" }
      switch field {
      case "名称": return (e.exam ? "考试 " : "") + e.title
      case "教室": return e.room
      case "教师": return e.teacher ?? ""
      case "开始": return a.format(e.date)
      case "结束": return e.end == nil ? "" : a.format(e.finish)
      case "节次": return e.slot ?? ""
      default:
        let active = state == "上课中"
        let min = Int(ceil((active ? e.finish : e.date).timeIntervalSince(now) / 60))
        return "\(min)分后" + (active ? (e.exam ? "结束" : "下课") : (e.exam ? "开考" : "上课"))
      }
    }.filter { !$0.isEmpty }
    return parts.isEmpty ? "▦" : parts.joined(separator: " · ")
  }
  mutating func migrate(_ old: Agenda, _ new: Agenda) {
    if old.sourceId != new.sourceId {
      overrides.removeAll()
      pending.removeAll()
      return
    }
    let exams = new.events.filter(\.exam)
    let ids = Set(exams.map(\.key))
    pending = pending.filter { ids.contains($0.key) }
    let removed = old.events.filter { $0.exam && !ids.contains($0.key) }
    let added = exams.filter { e in !old.events.contains { $0.key == e.key } }
    for e in removed {
      guard let rule = overrides.removeValue(forKey: e.key) else { continue }
      let matches = added.filter { $0.title == e.title && $0.term == e.term }
      if matches.count == 1
        && removed.filter({ $0.title == e.title && $0.term == e.term }).count == 1
      {
        overrides[matches[0].key] = rule
      } else {
        for m in added where m.title == e.title { pending[m.key] = rule }
      }
    }
  }
}

struct Cache: Codable {
  var agenda = Agenda()
  var options = Options()
  var updated: Date?
  static var shared: URL? {
    FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: "group.com.ltyksa.gltuschedule.mac")?
      .appendingPathComponent("schedule.json")
  }
}
@Model final class Record {
  var data: Data
  init(_ data: Data) { self.data = data }
}
