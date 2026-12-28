import SwiftUI
import UniformTypeIdentifiers

let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
  "Library/Application Support/UHFDesk/cards.json")
final class DockIcon: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard
      let icon = Bundle.main.url(forResource: "WaveTag", withExtension: "icns").flatMap({
        NSImage(contentsOf: $0)
      })
    else { return }
    NSApp.applicationIconImage = icon
    NSApp.dockTile.display()
    if CommandLine.arguments.contains("--check-icon"),
      let tiff = NSApp.applicationIconImage?.tiffRepresentation
    {
      try? tiff.write(
        to: file.deletingLastPathComponent().appendingPathComponent("icon-check.tiff"))
    }
  }
}
@main struct Desk: App {
  @NSApplicationDelegateAdaptor(DockIcon.self) var icon
  var body: some Scene {
    Window("UHF Desk", id: "main") { Panel().frame(minWidth: 920, minHeight: 590) }.defaultSize(
      width: 1110, height: 730
    ).windowToolbarStyle(.unified)
  }
}
let ink = Color(nsColor: .systemBlue)
func copyText(_ value: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(value, forType: .string)
}
struct Panel: View {
  @State var cards = [Snapshot]()
  @State var selected: String?
  @State var other = ""
  @State var query = ""
  @State var devices = [Module]()
  @State var port = ""
  @State var searching = false
  @State var seen = [String: [String]]()
  @State var draft: Snapshot?
  @State var draftName = ""
  @State var writing = false
  @State var receipt: WriteReceipt?
  @State var chooser = false
  @State var lastProbe = Date.distantPast
  var active: Module? { devices.first { $0.path == port } }
  func refresh(_ force: Bool = false) {
    guard !busy, !searching, target == nil else { return }
    let now = candidates()
    guard force || seen != now || Date().timeIntervalSince(lastProbe) > 15 else { return }
    seen = now
    lastProbe = Date()
    searching = true
    devices.removeAll { !(now[$0.id]?.contains($0.path) ?? false) }
    if active == nil { port = "" }
    DispatchQueue.global(qos: .utility).async {
      let found = discover(now) { try? Reader($0).info() }
      DispatchQueue.main.async {
        devices = found
        searching = false
        if active == nil { port = found.first?.path ?? "" }
        if force || status == "Проверка модуля…" {
          report(
            found.isEmpty
              ? "Считыватель не отвечает. Проверьте USB и питание."
              : "Поднесите одну метку к антенне", found.isEmpty)
        }
      }
    }
  }
  @State var status = "Проверка модуля…"
  @State var busy = false
  @State var failed = false
  @State var ready = false
  @State var tab = 0
  @State var editing: Snapshot?
  @State var useE = true
  @State var useU = false
  @State var target: Snapshot?
  @State var rename = false
  @State var remove = false
  @State var title = ""
  var card: Snapshot? { cards.first { $0.id == selected } }
  var filtered: [Snapshot] {
    cards.filter {
      query.isEmpty
        || "\($0.name) \($0.epc.hex) \($0.tid?.hex ?? "") \($0.chip)"
          .localizedCaseInsensitiveContains(query)
    }
  }
  func report(_ t: String, _ error: Bool = false) {
    status = t
    failed = error
  }
  func load() {
    do {
      if FileManager.default.fileExists(atPath: file.path) {
        cards = try JSONDecoder().decode([Snapshot].self, from: Data(contentsOf: file))
      }
      selected = cards.first?.id
      reset()
      ready = true
      refresh(true)
    } catch { report("Библиотека не открыта: " + error.localizedDescription, true) }
  }
  func reset() {
    other = cards.first { $0.id != selected }?.id ?? ""
    useE = true
    useU = false
    tab = 0
  }
  func store(_ list: [Snapshot], _ choice: String?) {
    do {
      let fm = FileManager.default
      try fm.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try JSONEncoder().encode(list).write(to: file, options: .atomic)
      cards = list
      query = ""
      selected = choice
      report("Библиотека обновлена")
    } catch { report("Не удалось сохранить: " + error.localizedDescription, true) }
  }
  func add(_ s: Snapshot) {
    var a = s
    a.uuid = UUID()
    a.date = Date().timeIntervalSince1970
    store([a] + cards, a.id)
  }
  func export(_ s: Snapshot) {
    let p = NSSavePanel()
    p.allowedContentTypes = [.json]
    p.nameFieldStringValue = s.name + ".json"
    if p.runModal() == .OK, let url = p.url {
      do {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(s).write(to: url, options: .atomic)
        report("Дамп сохранён: " + url.lastPathComponent)
      } catch { report(error.localizedDescription, true) }
    }
  }
  func restore() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.json]
    if p.runModal() == .OK, let u = p.url {
      do {
        let d = try Data(contentsOf: u)
        guard d.count < 100000 else { throw Fault("Файл слишком большой") }
        let s = try JSONDecoder().decode(Snapshot.self, from: d)
        guard (2...62).contains(s.epc.count), s.epc.count % 2 == 0, (s.user?.count ?? 0) <= 4096,
          (s.user?.count ?? 0) % 2 == 0, (s.tid?.count ?? 0) <= 64
        else { throw Fault("Неверная длина банка") }
        add(s)
      } catch { report("Не удалось открыть дамп: " + error.localizedDescription, true) }
    }
  }
  func run(_ op: Int, _ dest: Snapshot? = nil) {
    guard !busy else { return }
    guard !searching, active != nil else {
      let message = "Считыватель недоступен. Проверьте подключение и заново проверьте метку."
      if op == 3 { receipt = .failure(message) }
      report(message, true)
      return
    }
    let path = port
    let src = card
    let e = useE
    let u = useU
    guard !path.isEmpty else {
      report("Подключите считыватель и обновите список устройств", true)
      return
    }
    busy = true
    report(
      [
        "Подключение…", "Чтение EPC, TID и USER…", "Проверка целевой метки…",
        "Запись и контрольное чтение. Не двигайте метку.",
      ][op])
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let r = try Reader(path)
        let response = try r.info()
        guard isCompatibleReader(response) else {
          throw Fault("Устройство сменилось")
        }
        let value: Snapshot?
        if op == 3, let src, let dest {
          value = try r.transfer(src, dest, e, u)
        } else if op > 0 {
          let s = try r.inspect(includeUser: op != 2 || u)
          if op == 2, let src { _ = try changes(src, s, e, u) }
          value = s
        } else {
          value = nil
        }
        DispatchQueue.main.async {
          busy = false

          guard var s = value else {
            report("Модуль подключён")
            return
          }
          if op == 2 {
            target = s
            report("Сверьте TID и подтвердите запись")
            return
          }
          if op == 1, let t = s.tid { s.name = "Метка · " + String(t.hex.suffix(8)) }
          if op == 1 {
            draftName =
              cards.first { $0.epc == s.epc && ($0.tid == nil || $0.tid == s.tid) }?.name ?? s.name
            draft = s
            report("Метка прочитана")
            return
          }
          if op == 3 {
            receipt = .verified(epc: s.epc.hex, user: u)
            report("Запись подтверждена контрольным чтением")
          }
        }
      } catch {
        let msg = error.localizedDescription
        DispatchQueue.main.async {
          busy = false
          if !FileManager.default.fileExists(atPath: path) {
            port = ""
            devices = []
          }
          lastProbe = .distantPast
          if op == 3 { receipt = .failure(msg) }
          report(msg, true)
        }
      }
    }
  }
  var sidebar: some View {
    List(selection: $selected) {
      Section("Снимки · \(filtered.count)") {
        ForEach(filtered) { item in
          HStack(spacing: 10) {
            Image(systemName: item.tid == nil ? "tag" : "tag.fill").foregroundStyle(
              Color.accentColor
            ).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
              Text(item.name).fontWeight(.medium).lineLimit(1)
              Text(item.tid == nil ? "EPC …" + item.epc.hex.suffix(8) : item.chip).font(.caption)
                .foregroundStyle(.secondary).lineLimit(1)
            }
          }.padding(.vertical, 5).tag(item.id)
        }
      }
    }.listStyle(.sidebar).searchable(
      text: $query, placement: .sidebar, prompt: "Название, EPC или TID"
    ).navigationTitle("UHF Desk").navigationSplitViewColumnWidth(min: 215, ideal: 254, max: 340)
      .safeAreaInset(edge: .bottom) {
        Button {
          chooser.toggle()
        } label: {
          HStack {
            Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(
              active == nil ? Color.secondary : Color.green)
            Text(
              active == nil
                ? (searching ? "Поиск…" : "Нет считывателя")
                : (devices.count > 1
                  ? "Считыватель · " + String(active?.id.prefix(8) ?? "") : "Считыватель подключён")
            )
            .font(.callout)
            Spacer()
            Image(systemName: devices.count > 1 ? "chevron.up.chevron.down" : "info.circle").font(
              .caption)
          }
        }.buttonStyle(.plain).padding(16).popover(isPresented: $chooser) { deviceMenu }
      }
  }
  var deviceMenu: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Считыватели").font(.headline)
      if devices.isEmpty {
        Text("Не найден совместимый UHF-считыватель. Проверьте USB и питание.").foregroundStyle(
          .secondary)
      }
      ForEach(devices) { m in
        Button {
          port = m.path
          chooser = false
        } label: {
          HStack {
            VStack(alignment: .leading) {
              Text(m.model)
              Text(m.id).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            if port == m.path { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
          }
        }.buttonStyle(.plain)
      }
      Divider()
      Button("Обновить", systemImage: "arrow.clockwise") { refresh(true) }.disabled(searching)
    }.padding(18).frame(width: 270)
  }
  func detail(_ a: Snapshot) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack(spacing: 18) {
          TagArt(value: a.epc).frame(width: 118, height: 82).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 5) {
            Text(a.name).font(.system(size: 27, weight: .bold)).lineLimit(2)
            Text(a.chip).font(.headline).foregroundStyle(.secondary)
            Text(
              Date(timeIntervalSince1970: a.date),
              format: .dateTime.day().month(.wide).year().hour().minute()
            ).font(.callout).foregroundStyle(.secondary)
          }
          Spacer()
        }
        Picker("Раздел", selection: $tab) {
          Text("Данные").tag(0)
          Text("Память USER").tag(1)
          Text("Сравнить").tag(2)
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
        switch tab {
        case 1:
          if let bytes = a.user, !bytes.isEmpty {
            HStack {
              Text(a.capacity).font(.headline)
              Spacer()
              Button("Изменить копию…") { editing = a }
            }
            Dump(data: bytes)
          } else {
            ContentUnavailableView(
              a.user == nil ? "Нет данных USER" : "Нет доступной памяти USER",
              systemImage: "memorychip",
              description: Text(
                a.user == nil
                  ? "Считайте метку заново, чтобы проверить память."
                  : "При чтении метка не вернула ни одного слова USER."))
          }
        case 2: compare(a)
        default:
          BankSheet(s: a) { report($0 + " скопирован") }
          if let n = a.note { Label(n, systemImage: "info.circle").foregroundStyle(.secondary) }
        }
      }.frame(maxWidth: 810, alignment: .leading).padding(30).frame(maxWidth: .infinity)
    }
  }
  @ViewBuilder func compare(_ s: Snapshot) -> some View {
    if cards.count < 2 {
      Text("Считайте или импортируйте вторую метку.")
    } else {
      Picker("Сравнить с", selection: $other) {
        ForEach(cards.filter { $0.id != s.id }) { x in
          Text(x.name + " · " + String((x.tid ?? x.epc).hex.suffix(8))).tag(x.id)
        }
      }
      if let b = cards.first(where: { $0.id == other }) {
        ForEach(s.banks.indices, id: \.self) { i in
          let (key, a) = s.banks[i]
          let v = b.banks[i].1
          Divider()
          if let a, let v {
            let delta = diff(a, v)
            HStack {
              Text(key).bold()
              Spacer()
              Text(delta.isEmpty ? "Совпадает" : "Различий в байтах: \(delta.count)")
                .foregroundStyle(delta.isEmpty ? Color.secondary : Color.orange)
            }
            if !delta.isEmpty { Dump(data: a, against: v) }
          } else {
            Text(key + " · недостаточно данных").foregroundStyle(.secondary)
          }
        }
      }
    }
  }
  func writer(_ a: Snapshot) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Запись на метку").font(.title.bold())
      Text("Источник: " + a.name).font(.headline)
      Toggle("EPC   ·   " + a.epc.hex, isOn: $useE)
      Toggle("USER   ·   " + a.capacity, isOn: $useU).disabled(a.user?.isEmpty != false)
      Text("TID и PC не меняются. Если USER на цели больше, остаток сохранится.").foregroundStyle(
        .secondary)
      Divider()
      Label("Уберите оригинал и поднесите только целевую метку.", systemImage: "wave.3.right").font(
        .headline)
      Text(
        "Сначала проверим совместимость и покажем изменения. Без подтверждения запись не начнётся.")
      if busy {
        ProgressView(status).controlSize(.small)
      } else if failed || active == nil {
        Text(active == nil ? "Подключите считыватель" : status).foregroundStyle(.orange)
      }
      HStack {
        Button("Отмена") { writing = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Проверить метку") { run(2) }.buttonStyle(.borderedProminent).disabled(
          active == nil || searching || (!useE && !useU))
      }
    }.padding(26).frame(width: 530).disabled(busy).interactiveDismissDisabled(busy)
  }
  @ToolbarContentBuilder var actions: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      Button("Считать", systemImage: "wave.3.right") { run(1) }.labelStyle(.titleAndIcon)
        .buttonStyle(.glassProminent).keyboardShortcut("r").disabled(
          active == nil || searching || !ready
        ).help("Считать метку (⌘R)")
    }.sharedBackgroundVisibility(.hidden)
    ToolbarItem(placement: .primaryAction) {
      Button("Записать…", systemImage: "square.and.arrow.down.on.square") {
        useE = true
        useU = false
        failed = false
        receipt = nil
        writing = true
      }.labelStyle(.titleAndIcon).disabled(card == nil || active == nil)
    }
    ToolbarItem {
      Menu("Действия", systemImage: "ellipsis") {
        if let a = card {
          Button("Переименовать…", systemImage: "pencil") {
            title = a.name
            rename = true
          }
          Button("Экспорт дампа…", systemImage: "square.and.arrow.up") { export(a) }
            .keyboardShortcut("e")
        }
        Button("Импорт дампа…", systemImage: "square.and.arrow.down") { restore() }.disabled(!ready)
        Button("Проверить подключение", systemImage: "arrow.clockwise") { refresh(true) }
        Divider()
        Button("Удалить снимок…", systemImage: "trash", role: .destructive) { remove = true }
          .disabled(card == nil)
      }
    }
  }
  var body: some View {
    NavigationSplitView {
      sidebar
    } detail: {
      VStack(spacing: 0) {
        if let a = card {
          detail(a)
        } else {
          ContentUnavailableView(
            "Считайте первую метку", systemImage: "wave.3.right",
            description: Text("Поднесите метку и нажмите ⌘R или импортируйте дамп через меню «…»."))
        }
        HStack {
          if busy {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: failed ? "exclamationmark.triangle" : "info.circle").foregroundStyle(
              failed ? Color.orange : Color.secondary)
          }
          Text(status).font(.callout).foregroundStyle(.secondary)
          Spacer()
          if active == nil { Button("Найти считыватель") { refresh(true) }.disabled(searching) }
        }.padding(.horizontal, 24).padding(.vertical, 12)
      }.navigationTitle(tab == 2 ? "Сравнение" : "Библиотека").toolbar { actions }
    }
    .disabled(busy).onAppear { load() }.onChange(of: selected) { _, _ in reset() }.onReceive(
      Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    ) { _ in refresh() }
    .sheet(item: $draft) { a in
      VStack(alignment: .leading, spacing: 16) {
        Text("Метка прочитана").font(.title.bold())
        Text(a.chip).foregroundStyle(.secondary)
        BankSheet(s: a) { _ in }
        if let n = a.note { Text(n).foregroundStyle(.orange) }
        TextField("Название снимка", text: $draftName).textFieldStyle(.roundedBorder).controlSize(
          .large)
        if failed { Text(status) }
        HStack {
          Button("Не сохранять") {
            draft = nil
            report("Снимок не сохранён")
          }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Сохранить в библиотеку") {
            var item = a
            item.name = draftName
            add(item)
            if !failed {
              draft = nil
              report("Снимок сохранён")
            }
          }.keyboardShortcut(.defaultAction).disabled(
            draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }.padding(26).frame(width: 560)
    }
    .sheet(item: $editing) { s in Editor(s: s) { add($0) } }
    .alert("Название снимка", isPresented: $rename) {
      TextField("Название", text: $title)
      Button("Отмена", role: .cancel) {}
      Button("Сохранить") {
        var a = cards
        if let i = a.firstIndex(where: { $0.id == selected }) {
          a[i].name = title
          store(a, selected)
        }
      }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .alert("Удалить снимок из библиотеки?", isPresented: $remove) {
      Button("Отмена", role: .cancel) {}
      Button("Удалить", role: .destructive) {
        let list = cards.filter { $0.id != selected }
        store(list, list.first?.id)
      }
    } message: {
      Text(card?.name ?? "")
    }
    .sheet(isPresented: $writing) {
      if let receipt {
        VStack(alignment: .leading, spacing: 16) {
          Label(receipt.title, systemImage: receipt.symbol).font(.title2.bold())
            .foregroundStyle(receipt.success ? Color.green : Color.orange)
          Text(receipt.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          HStack {
            if !receipt.success {
              Button("Проверить заново") {
                self.receipt = nil
                failed = false
              }
            }
            Spacer()
            Button("Готово") { writing = false }.keyboardShortcut(.defaultAction)
          }
        }.padding(26).frame(width: 530)
      } else if let a = card {
        writer(a)
          .alert(
            "Перезаписать физическую метку?",
            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
            presenting: target
          ) { d in
            Button("Отмена", role: .cancel) { report("Запись отменена") }
            Button("Записать", role: .destructive) {
              target = nil
              run(3, d)
            }
          } message: { d in
            Text(
              "Источник: \(a.name)\nЦель TID: \(d.tid?.hex ?? "")\nEPC: \(d.epc.hex)\n"
                + (useE ? "Новый EPC: \(card?.epc.hex ?? "")\n" : "")
                + (useU ? "USER: заменить первые \(card?.user?.count ?? 0) байт\n" : "")
                + "Прерывание может оставить частично записанные данные.")
          }
      }
    }
  }
}
