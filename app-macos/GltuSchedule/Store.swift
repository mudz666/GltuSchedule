import ServiceManagement
import SwiftData
import SwiftUI
import UserNotifications
import WidgetKit

@MainActor final class Store: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
  @Published var tick = Date()
  private var clock: Timer?
  @Published var page = "今天"
  private var window: NSWindow?
  func show(_ name: String) {
    page = name
    if window == nil {
      let view = Dashboard(tab: Binding(get: { self.page }, set: { self.page = $0 }))
        .environmentObject(self)
        .frame(minWidth: 850, minHeight: 580)
      let w = NSWindow(contentViewController: NSHostingController(rootView: view))
      w.title = "桂旅课表"
      w.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
      w.isReleasedWhenClosed = false
      w.setContentSize(NSSize(width: 1100, height: 720))
      w.center()
      w.setFrameAutosaveName("ScheduleWindow")
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  @Published var cache = Cache()
  @Published var status = "打开设备同步，扫码连接手机"
  @Published var qr: NSImage?
  @Published var warning = ""
  @Published var notices = ""
  @Published var login = SMAppService.mainApp.status == .enabled
  let receiver = Receiver()
  private var container: ModelContainer?
  private var record: Record?
  private var work: Task<Void, Never>?
  private let center = UNUserNotificationCenter.current()
  var a: Agenda { cache.agenda }
  var o: Options {
    get { cache.options }
    set {
      var next = cache
      next.options = newValue
      do { try save(next) } catch { warning = error.localizedDescription }
    }
  }
  override init() {
    super.init()
    clock = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        let now = Date()
        if Int(now.timeIntervalSince1970) / 3600 != Int(self.tick.timeIntervalSince1970) / 3600 {
          self.schedule()
        }
        self.tick = now
      }
    }
    #if DEBUG
      if let path = ProcessInfo.processInfo.environment["GLTU_TEST_FIXTURE"] {
        do {
          let fixture = try Data(contentsOf: URL(fileURLWithPath: path))
          cache.agenda = try JSONDecoder().decode(Agenda.self, from: fixture)
          cache.updated = Date()
          let db = try ModelContainer(
            for: Record.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
          container = db
          let item = Record(try JSONEncoder().encode(cache))
          db.mainContext.insert(item)
          try db.mainContext.save()
          guard try db.mainContext.fetch(FetchDescriptor<Record>()).count == 1 else { exit(3) }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.show("周课表")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
              guard self.window?.isVisible == true else { exit(2) }
              print("GLTU smoke test passed")
              exit(0)
            }
          }
        } catch {
          print(error)
          exit(1)
        }
        return
      }
    #endif
    do {
      let db = try ModelContainer(for: Record.self)
      container = db
      record = try db.mainContext.fetch(FetchDescriptor<Record>()).first
      if let record { cache = try JSONDecoder().decode(Cache.self, from: record.data) }
      receiver.update = { [weak self] in self?.status = $0 }
      receiver.paired = { [weak self] in self?.qr = nil }
      receiver.accept = { [weak self] a, source in
        guard let self else { throw CocoaError(.fileWriteUnknown) }
        try a.validate(source: source, previous: self.a)
        guard a.sourceId != self.a.sourceId || a.revision != self.a.revision else { return }
        var next = self.cache
        next.options.migrate(self.a, a)
        next.agenda = a
        next.updated = Date()
        let changed = self.a.sourceId == source && Set(self.a.events) != Set(a.events)
        try self.save(next)
        self.status = "同步成功 · \(a.events.count) 项安排"
        if changed && self.o.changes && !self.o.muted(Date(), a.calendar) {
          let content = UNMutableNotificationContent()
          content.title = "课表已更新"
          content.body = "手机同步了新的课程或考试安排，请查看最新课表。"
          self.center.add(.init(identifier: "change", content: content, trigger: nil))
        }
      }
      if try Vault.read("pair") != nil {
        status = "等待手机连接"
        try receiver.start()
      }
    } catch { warning = error.localizedDescription }
    center.delegate = self
    if !UserDefaults.standard.bool(forKey: "setup") {
      setLogin(true)
      authorize()
      UserDefaults.standard.set(true, forKey: "setup")
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(schedule), name: NSWorkspace.didWakeNotification, object: nil)
    schedule()
  }
  func authorize() {
    center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
      DispatchQueue.main.async {
        self.notices = ok ? "已允许通知" : "请在系统设置中允许通知"
        self.schedule()
      }
    }
  }
  func setLogin(_ value: Bool) {
    do {
      if value {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch { warning = "登录项：" + error.localizedDescription }
    login = SMAppService.mainApp.status == .enabled
  }
  func generate() {
    do {
      qr = try receiver.qr()
      status = "请在两分钟内扫码"
    } catch { status = "无法生成配对码：" + error.localizedDescription }
  }
  private func save(_ next: Cache) throws {
    guard let container else { throw CocoaError(.fileWriteUnknown) }
    let data = try JSONEncoder().encode(next)
    let item = record ?? Record(data)
    if record == nil { container.mainContext.insert(item) }
    item.data = data
    do { try container.mainContext.save() } catch {
      container.mainContext.rollback()
      throw error
    }
    record = item
    cache = next
    if let url = Cache.shared {
      do {
        try data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
      } catch { warning = "组件共享失败：" + error.localizedDescription }
    } else {
      warning = "无法访问组件共享目录，请检查 App Groups 签名"
    }
    schedule()
  }
  @objc func schedule() {
    work?.cancel()
    work = Task {
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled else { return }
      let now = Date()
      let list = cache.options.alerts(for: a, now: now)
      center.removeAllPendingNotificationRequests()
      for (index, item) in list.prefix(60).enumerated() {
        if Task.isCancelled { return }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(
          timeInterval: max(1, item.date.timeIntervalSinceNow), repeats: false)
        do {
          try await center.add(
            .init(identifier: "agenda-\(index)", content: content, trigger: trigger))
        } catch {
          notices = error.localizedDescription
          break
        }
      }
    }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
  }
}
