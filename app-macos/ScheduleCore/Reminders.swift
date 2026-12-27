import Foundation

struct AlertItem {
  let date: Date
  let title, body: String
}

extension Options {
  func muted(_ date: Date, _ calendar: Calendar) -> Bool {
    let t = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    return quiet && (from <= until ? t >= from && t < until : t >= from || t < until)
  }
  func alerts(for a: Agenda, now: Date) -> [AlertItem] {
    var items = [AlertItem]()
    let cal = a.calendar
    func add(_ date: Date, _ title: String, _ body: @autoclosure () -> String) {
      guard date > now, !muted(date, cal) else { return }
      items.append(AlertItem(date: date, title: title, body: body()))
    }
    for e in a.events where e.finish > now && (e.exam || !a.conflict(e)) {
      let text = template.replacingOccurrences(of: "{名称}", with: e.title)
        .replacingOccurrences(of: "{时间}", with: a.format(e.date))
        .replacingOccurrences(of: "{地点}", with: e.details)
      let value = overrides[e.key] ?? (e.exam ? examDefault : courseDefault) ?? String(e.minutes)
      for min in Set(
        value.split(separator: ",").compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) }))
      where (0...525600).contains(min) {
        add(
          e.date.addingTimeInterval(-Double(min) * 60), (e.exam ? "考试" : "课程") + " · \(min) 分钟后开始",
          text)
      }
      if !e.exam {
        if starts { add(e.date, "上课了", text) }
        if ends { add(e.finish, "下课了", text) }
      }
    }
    for (day, events) in Dictionary(
      grouping: a.events.filter { $0.date >= cal.startOfDay(for: now) },
      by: { cal.startOfDay(for: $0.date) })
    {
      let body = events.sorted { $0.start < $1.start }.map {
        a.format($0.date) + " " + ($0.exam ? "[考试] " : "") + $0.title
      }.joined(separator: " · ")
      if daily >= 0 { add(day.addingTimeInterval(Double(daily) * 60), "今日安排", body) }
      let next = tomorrow ?? a.tomorrow
      if next >= 0 {
        add(
          cal.date(byAdding: .day, value: -1, to: day)!.addingTimeInterval(Double(next) * 60),
          "明日安排", body)
      }
    }
    return items.sorted { $0.date < $1.date }
  }
}
