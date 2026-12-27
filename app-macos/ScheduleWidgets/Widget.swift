import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
  let date: Date
  let cache: Cache
}
struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> Entry { Entry(date: Date(), cache: Cache()) }
  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(Entry(date: Date(), cache: read()))
  }
  func read() -> Cache {
    guard let url = Cache.shared, let data = try? Data(contentsOf: url),
      let cache = try? JSONDecoder().decode(Cache.self, from: data)
    else { return Cache() }
    return cache
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    let c = read()
    let now = Date()
    let midnight = c.agenda.calendar.dateInterval(of: .day, for: now)!.end
    let dates = Set(
      c.agenda.day(now).flatMap { [$0.date, $0.finish] }.filter { $0 > now && $0 < midnight })
    completion(
      Timeline(
        entries: ([now] + dates.sorted()).map { Entry(date: $0, cache: c) },
        policy: .after(midnight)))
  }
}
struct WidgetView: View {
  @Environment(\.widgetFamily) var size
  let entry: Entry
  var a: Agenda { entry.cache.agenda }
  var o: Options { entry.cache.options }
  func info(_ e: Lesson) -> String {
    let f = o.widgetFields
    return [
      f.contains("开始") ? a.format(e.date) : "",
      f.contains("结束") && e.end != nil ? a.format(e.finish) : "", f.contains("教室") ? e.room : "",
      f.contains("教师") ? e.teacher ?? "" : "", f.contains("节次") ? e.slot ?? "" : "",
    ].filter { !$0.isEmpty }.joined(separator: " · ")
  }
  func rows(_ date: Date) -> [Lesson] {
    a.day(date).filter { (o.past || $0.finish > entry.date) && ($0.exam || !a.conflict($0)) }
  }
  var body: some View {
    let date = entry.date
    VStack(alignment: .leading, spacing: 6) {
      Text(a.format(date, "M 月 d 日 EEEE")).font(.caption.bold()).foregroundStyle(.secondary)
      if entry.cache.updated == nil {
        Text("打开桂旅课表\n同步手机数据")
      } else if size == .systemSmall {
        if let e = a.priority(date).first {
          Text((e.exam ? "考试 " : "") + e.title).font(.headline).foregroundStyle(o.color(e))
          Text(info(e)).font(.caption)
          HStack {
            Text(e.date > date ? "距开始" : "剩余")
            Text(e.date > date ? e.date : e.finish, style: .timer)
          }.font(.caption)
        } else {
          Text("今日无剩余安排")
        }
      } else if size == .systemLarge {
        let start = a.calendar.dateInterval(of: .weekOfYear, for: date)!.start
        ForEach(0..<(o.weekends ? 7 : 5), id: \.self) { i in
          let d = a.calendar.date(byAdding: .day, value: i, to: start)!
          let list = rows(d)
          HStack {
            Text(a.format(d, "E")).font(.caption.bold())
            if list.isEmpty { Text("—").foregroundStyle(.secondary) }
            ForEach(list.prefix(3)) { e in
              VStack(alignment: .leading) {
                Text((e.exam ? "考 " : "") + e.title).bold()
                Text(info(e))
              }.font(.caption2).lineLimit(1).foregroundStyle(o.color(e))
            }
            if list.count > 3 { Text("+\(list.count-3)").font(.caption2) }
          }.frame(maxHeight: .infinity)
        }
      } else {
        let list = rows(date)
        if list.isEmpty { Text("今日无安排") }
        ForEach(list.prefix(4)) { e in
          HStack {
            Text((e.exam ? "考试 " : "") + e.title).bold().foregroundStyle(o.color(e))
            Spacer()
            Text(info(e))
          }.font(.caption).lineLimit(1)
        }
        if list.count > 4 { Text("另有 \(list.count-4) 项").font(.caption2) }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .containerBackground(.background, for: .widget)
  }
}
@main struct ScheduleWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Schedule", provider: Provider()) { WidgetView(entry: $0) }
      .configurationDisplayName("桂旅课表").description("下一节、今日安排和本周课表")
      .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
