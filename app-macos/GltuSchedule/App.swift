import Combine
import ServiceManagement
import SwiftUI

@main struct ScheduleApp: App {
  @StateObject private var store = Store()
  var body: some Scene {
    MenuBarExtra {
      Panel().environmentObject(store)
    } label: {
      Text(store.a.monday == 0 ? "▦ 课表" : store.o.menu(store.a, store.tick))
    }.menuBarExtraStyle(.window)
  }
}

struct Panel: View {
  @EnvironmentObject var store: Store
  @State var date = Date()
  func show(_ name: String) {
    store.show(name)
  }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Label("桂旅课表", systemImage: "calendar").font(.headline)
        Spacer()
        Button("设备同步", systemImage: "qrcode") { show("设备同步") }
        Button("设置", systemImage: "gear") { show("外观与菜单栏") }
        Button("退出", systemImage: "power") { NSApp.terminate(nil) }
      }.labelStyle(.iconOnly).buttonStyle(.borderless)
      DateBar(date: $date)
      ScrollView { DayList(date: date) }.frame(height: 295)
      Divider()
      HStack {
        Button("同步", systemImage: "arrow.triangle.2.circlepath") { store.receiver.refresh() }
        Spacer()
        Button(store.cache.updated == nil ? "扫码连接手机" : "完整课表") {
          show(store.cache.updated == nil ? "设备同步" : "周课表")
        }
        .buttonStyle(.borderedProminent)
      }
      Text(store.status).font(.caption).foregroundStyle(.secondary)
    }.padding(16).frame(width: 370).onAppear { date = Date() }
  }
}

struct Dashboard: View {
  @EnvironmentObject var store: Store
  @Binding var tab: String
  @State var date = Date()
  @State var query = ""
  let pages = ["今天", "周课表", "月视图", "全部课程", "考试安排", "设备同步", "通知", "外观与菜单栏"]
  let symbols = [
    "sun.max", "calendar.day.timeline.left", "calendar", "books.vertical", "graduationcap",
    "iphone", "bell", "slider.horizontal.3",
  ]
  var body: some View {
    NavigationSplitView {
      List(selection: $tab) {
        ForEach(pages.indices, id: \.self) { i in
          if i == 5 { Divider() }
          Label(pages[i], systemImage: symbols[i]).tag(pages[i]).padding(.vertical, 4)
        }
      }.navigationSplitViewColumnWidth(178)
        .safeAreaInset(edge: .bottom) {
          VStack(alignment: .leading) {
            Text(store.status)
            if let last = store.cache.updated { Text("上次同步 " + store.a.format(last, "M/d HH:mm")) }
            if !store.warning.isEmpty { Text(store.warning).foregroundStyle(.orange) }
          }.font(.caption).foregroundStyle(.secondary).padding()
        }
    } detail: {
      VStack(alignment: .leading, spacing: 14) {
        if let pending = store.o.pending.keys.sorted().first,
          let e = store.a.events.first(where: { $0.key == pending })
        {
          HStack {
            Text("「\(e.title)」可能已改期，沿用原提醒？")
            Button("沿用") {
              store.o.overrides[pending] = store.o.pending[pending]
              store.o.pending[pending] = nil
            }
            Button("跟随手机") { store.o.pending[pending] = nil }
          }.padding(10).background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        if tab == "设备同步" {
          Devices()
        } else if tab == "通知" {
          NoticeSettings()
        } else if tab == "外观与菜单栏" {
          Appearance()
        } else if store.cache.updated == nil {
          ContentUnavailableView {
            Label("从手机带来你的课表", systemImage: "iphone.and.arrow.forward")
          } description: {
            Text("在同一局域网内，打开 Android 课表的设置并扫码。")
          } actions: {
            Button("连接手机") { tab = "设备同步" }.buttonStyle(.borderedProminent)
          }
        } else if tab == "周课表" || tab == "月视图" {
          DateBar(date: $date, unit: tab == "周课表" ? .weekOfYear : .month)
          CalendarBoard(date: $date, month: tab == "月视图")
        } else if tab == "今天" {
          DateBar(date: $date)
          ScrollView { DayList(date: date) }
        } else {
          TextField("搜索名称、老师或教室", text: $query).textFieldStyle(.roundedBorder)
          ScrollView { Catalog(exams: tab == "考试安排", query: query) }
        }
      }.padding(20).navigationTitle(tab)
        .onChange(of: tab) { _, _ in
          date = Date()
          query = ""
        }
    }
  }
}
struct DateBar: View {
  @EnvironmentObject var store: Store
  @Binding var date: Date
  var unit: Calendar.Component = .day
  var body: some View {
    HStack {
      Text(store.a.format(date, unit == .month ? "yyyy 年 M 月" : "M 月 d 日 EEEE")).font(
        .title3.bold())
      if store.a.monday > 0 { Text("第 \(store.a.week(date)) 周").foregroundStyle(.secondary) }
      Spacer()
      Button("上一页", systemImage: "chevron.left") { move(-1) }.labelStyle(.iconOnly)
      Button("今天") { date = Date() }
      Button("下一页", systemImage: "chevron.right") { move(1) }.labelStyle(.iconOnly)
    }
  }
  func move(_ n: Int) { date = store.a.calendar.date(byAdding: unit, value: n, to: date) ?? date }
}
struct DayList: View {
  @EnvironmentObject var store: Store
  var date: Date
  var body: some View {
    let rows = store.a.day(date)
    LazyVStack(spacing: 10) {
      if rows.isEmpty { ContentUnavailableView("当天没有安排", systemImage: "cup.and.saucer") }
      ForEach(rows) { e in Card(e: e) }
    }
  }
}
struct Catalog: View {
  @EnvironmentObject var store: Store
  var exams: Bool
  var query: String
  var body: some View {
    let rows = store.a.events.filter {
      $0.exam == exams
        && (query.isEmpty || ($0.title + $0.details).localizedCaseInsensitiveContains(query))
    }
    let unique = Dictionary(grouping: rows, by: \.key).values.compactMap {
      $0.min { $0.start < $1.start }
    }.sorted { $0.start < $1.start }
    LazyVStack {
      if unique.isEmpty { ContentUnavailableView("没有匹配的安排", systemImage: "calendar") }
      ForEach(unique) { e in Card(e: e, showDate: true) }
    }
  }
}
struct Card: View {
  @EnvironmentObject var store: Store
  var e: Lesson
  var showDate = false
  var compact = false
  @State private var detail = false
  var body: some View {
    let a = store.a
    let color = store.o.color(e)
    Button {
      detail = true
    } label: {
      HStack {
        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 4)
        VStack(alignment: .leading, spacing: 5) {
          Text((e.exam ? "考试 · " : "") + e.title).font(.headline)
          Text(
            a.format(e.date, showDate ? "M/d E HH:mm" : "HH:mm")
              + (e.end == nil ? " 开考" : " – " + a.format(e.finish))
          ).monospacedDigit()
          Text(e.details).foregroundStyle(.secondary)
          if a.conflict(e) { Text("时间冲突 · 考试优先").foregroundStyle(.red) }
          if !compact {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
              if e.date <= ctx.date && e.finish > ctx.date {
                ProgressView(
                  value: ctx.date.timeIntervalSince(e.date) / e.finish.timeIntervalSince(e.date)
                ).tint(color)
                Text("剩余 \(Int(ceil(e.finish.timeIntervalSince(ctx.date)/60))) 分钟")
              } else if e.exam && e.date > ctx.date {
                Text(e.date, style: .relative).foregroundStyle(color)
              }
            }
          }
        }.font(.callout)
        Spacer(minLength: 0)
      }.padding(compact ? 5 : 12).background(
        color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }.buttonStyle(.plain).popover(isPresented: $detail) { Details(e: e) }
  }
}
struct Details: View {
  @EnvironmentObject var store: Store
  let e: Lesson
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(e.title).font(.title2.bold())
      Text(
        store.a.format(e.date, "yyyy/M/d E HH:mm")
          + (e.end == nil ? " 开考" : " – " + store.a.format(e.finish)))
      Text(e.details)
      if let weeks = e.weeks { Text(weeks + " · 第 " + (e.slot ?? "") + " 节") }
      ForEach(store.a.events.filter { $0.exam != e.exam && e.overlaps($0) }) { item in
        Text("冲突 · " + item.title).foregroundStyle(.red)
      }
      Divider()
      Text("单独提醒 · 提前分钟数").font(.headline)
      TextField(
        "跟随默认设置",
        text: Binding(
          get: { store.o.overrides[e.key] ?? "" },
          set: { store.o.overrides[e.key] = $0.isEmpty ? nil : $0 }))
      Text("多次提醒用英文逗号分隔，-1 关闭，留空恢复默认。").font(.caption)
    }.padding().frame(width: 330)
  }
}
struct CalendarBoard: View {
  @EnvironmentObject var store: Store
  @Binding var date: Date
  let month: Bool
  var body: some View {
    let a = store.a
    let cal = a.calendar
    let first = cal.dateInterval(of: month ? .month : .weekOfYear, for: date)!.start
    let start = cal.dateInterval(of: .weekOfYear, for: first)!.start
    ScrollView([.horizontal, .vertical]) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.fixed(120), alignment: .top), count: 7),
        alignment: .leading
      ) {
        ForEach(0..<(month ? 42 : 7), id: \.self) { i in
          let d = cal.date(byAdding: .day, value: i, to: start)!
          VStack(alignment: .leading, spacing: 6) {
            Text(a.format(d, "E M/d")).font(.headline).foregroundStyle(
              cal.isDateInToday(d) ? Color.accentColor : Color.secondary)
            ForEach(a.day(d)) { e in Card(e: e, compact: true) }
          }.padding(4).frame(
            maxWidth: .infinity, minHeight: month ? 90 : 400, alignment: .topLeading
          )
          .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
      }
    }
  }
}
