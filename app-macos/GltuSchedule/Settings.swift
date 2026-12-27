import ServiceManagement
import SwiftUI

struct Devices: View {
  @EnvironmentObject var store: Store
  var body: some View {
    VStack(spacing: 18) {
      if let image = store.qr {
        Image(nsImage: image).interpolation(.none).resizable().frame(width: 240, height: 240)
          .padding(22).background(.white, in: RoundedRectangle(cornerRadius: 16))
      } else {
        Image(systemName: "iphone.and.arrow.forward").font(.system(size: 54)).foregroundStyle(.teal)
      }
      Text(store.status).font(.headline)
      Text("连接同一局域网，在手机课表的「设置」中选择「扫码配对」。\n配对码两分钟内有效，请勿分享。重新配对会替换原设备。").multilineTextAlignment(
        .center)
      HStack {
        Button("生成配对码") { store.generate() }.buttonStyle(.borderedProminent)
        Button("立即同步") { store.receiver.refresh() }
        Button("解除绑定", role: .destructive) {
          do {
            try store.receiver.revoke()
            store.qr = nil
          } catch { store.warning = error.localizedDescription }
        }
      }
      Toggle("登录后静默启动", isOn: Binding(get: { store.login }, set: store.setLogin))
      Button("管理系统登录项") { SMAppService.openSystemSettingsLoginItems() }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
struct Appearance: View {
  @EnvironmentObject var store: Store
  @State var state = states[0]
  var body: some View {
    Form {
      Section("菜单栏") {
        Picker("状态", selection: $state) { ForEach(states, id: \.self) { Text($0) } }
        Text(store.o.menu(store.a, Date(), preview: state)).font(.headline)
        TextField(
          "自定义文字",
          text: Binding(get: { store.o.custom[state] ?? "" }, set: { store.o.custom[state] = $0 }))
        let selected = store.o.menus[state] ?? []
        ForEach(selected, id: \.self) { item in
          HStack {
            Image(systemName: "line.3.horizontal")
            Text(item)
            Spacer()
            Button("移除") { store.o.menus[state]?.removeAll { $0 == item } }
          }.contentShape(Rectangle()).draggable(item)
            .dropDestination(for: String.self) { values, _ in
              guard let first = values.first, let i = selected.firstIndex(of: item),
                let j = selected.firstIndex(of: first)
              else { return false }
              var next = selected
              next.remove(at: j)
              next.insert(first, at: i)
              store.o.menus[state] = next
              return true
            }
        }
        HStack {
          Menu("添加字段") {
            ForEach(fields.filter { !selected.contains($0) }, id: \.self) { f in
              Button(f) { store.o.menus[state, default: []].append(f) }
            }
          }
          Button("恢复默认") {
            store.o.menus[state] = Options().menus[state]
            store.o.custom[state] = Options().custom[state]
          }
        }
      }
      Section("桌面组件") {
        Toggle("显示已结束的安排", isOn: $store.o.past)
        Toggle("周课表显示周末", isOn: $store.o.weekends)
        Picker("课程颜色", selection: $store.o.palette) {
          ForEach(Array(["自动配色", "青绿", "靛蓝", "橙色", "蓝色", "紫色", "绿色"].enumerated()), id: \.offset) {
            i, name in Text(name).tag(i)
          }
        }
        ForEach(["开始", "结束", "教室", "教师", "节次"], id: \.self) { f in
          Toggle(
            f,
            isOn: Binding(
              get: { store.o.widgetFields.contains(f) },
              set: { v in
                if v { store.o.widgetFields.insert(f) } else { store.o.widgetFields.remove(f) }
              }))
        }
      }
    }.formStyle(.grouped)
  }
}
struct MinuteField: View {
  let title: String
  @Binding var value: Int
  var body: some View {
    DatePicker(
      title,
      selection: Binding(
        get: {
          Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(max(0, value)) * 60)
        },
        set: { d in
          value =
            Calendar.current.component(.hour, from: d) * 60
            + Calendar.current.component(.minute, from: d)
        }), displayedComponents: .hourAndMinute)
  }
}
struct NoticeSettings: View {
  @EnvironmentObject var store: Store
  var body: some View {
    Form {
      Section("通知权限") {
        Button("允许系统通知") { store.authorize() }
        Text(store.notices)
      }
      Section("提前分钟数 · 逗号分隔多次提醒，-1 关闭，留空跟随手机") {
        TextField(
          "课前提醒",
          text: Binding(
            get: { store.o.courseDefault ?? "" },
            set: { store.o.courseDefault = $0.isEmpty ? nil : $0 }))
        TextField(
          "考前提醒",
          text: Binding(
            get: { store.o.examDefault ?? "" }, set: { store.o.examDefault = $0.isEmpty ? nil : $0 }
          ))
        TextField("通知内容", text: $store.o.template)
        Text("可用字段 {名称}、{时间}、{地点}。点击课程或考试卡片可单独设置。")
        Toggle("上课提醒", isOn: $store.o.starts)
        Toggle("下课提醒", isOn: $store.o.ends)
        Toggle("课表变动", isOn: $store.o.changes)
      }
      Section("每日安排") {
        Toggle(
          "今日课表", isOn: Binding(get: { store.o.daily >= 0 }, set: { store.o.daily = $0 ? 420 : -1 })
        )
        if store.o.daily >= 0 { MinuteField(title: "发送时间", value: $store.o.daily) }
        Toggle(
          "明日预告",
          isOn: Binding(
            get: { (store.o.tomorrow ?? store.a.tomorrow) >= 0 },
            set: { store.o.tomorrow = $0 ? 1200 : -1 }))
        if (store.o.tomorrow ?? store.a.tomorrow) >= 0 {
          MinuteField(
            title: "预告时间",
            value: Binding(
              get: { store.o.tomorrow ?? store.a.tomorrow }, set: { store.o.tomorrow = $0 }))
        }
        Button("明日预告恢复跟随手机") { store.o.tomorrow = nil }
      }
      Section("免打扰") {
        Toggle("静音时段内跳过提醒", isOn: $store.o.quiet)
        MinuteField(title: "开始", value: $store.o.from)
        MinuteField(title: "结束", value: $store.o.until)
      }
    }.formStyle(.grouped)
  }
}
