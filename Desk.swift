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
  @AppStorage("interfaceLanguage") var language = "en"
  var body: some Scene {
    Window("UHF Desk", id: "main") {
      Panel().environment(\.locale, Locale(identifier: language)).frame(
        minWidth: 920, minHeight: 590)
    }.defaultSize(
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
  @AppStorage("interfaceLanguage") var language = "en"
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
        if force || status == tr("Проверка модуля…", "Checking reader…") {
          report(
            found.isEmpty
              ? tr(
                "Считыватель не отвечает. Проверьте USB и питание.",
                "Reader did not respond. Check USB and power.")
              : tr("Поднесите одну метку к антенне", "Place one tag near the antenna"),
            found.isEmpty)
        }
      }
    }
  }
  @State var status = tr("Проверка модуля…", "Checking reader…")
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
    } catch {
      report(
        tr("Библиотека не открыта: ", "Could not open library: ") + error.localizedDescription, true
      )
    }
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
      report(tr("Библиотека обновлена", "Library updated"))
    } catch {
      report(tr("Не удалось сохранить: ", "Could not save: ") + error.localizedDescription, true)
    }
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
        report(tr("Дамп сохранён: ", "Dump saved: ") + url.lastPathComponent)
      } catch { report(error.localizedDescription, true) }
    }
  }
  func restore() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.json]
    if p.runModal() == .OK, let u = p.url {
      do {
        let d = try Data(contentsOf: u)
        guard d.count < 100000 else { throw Fault(tr("Файл слишком большой", "File is too large")) }
        let s = try JSONDecoder().decode(Snapshot.self, from: d)
        guard (2...62).contains(s.epc.count), s.epc.count % 2 == 0, (s.user?.count ?? 0) <= 4096,
          (s.user?.count ?? 0) % 2 == 0, (s.tid?.count ?? 0) <= 64
        else { throw Fault(tr("Неверная длина банка", "Invalid memory bank length")) }
        add(s)
      } catch {
        report(
          tr("Не удалось открыть дамп: ", "Could not open dump: ") + error.localizedDescription,
          true)
      }
    }
  }
  func run(_ op: Int, _ dest: Snapshot? = nil) {
    guard !busy else { return }
    guard !searching, active != nil else {
      let message = tr(
        "Считыватель недоступен. Проверьте подключение и заново проверьте метку.",
        "Reader unavailable. Check its connection and verify the tag again.")
      if op == 3 { receipt = .failure(message) }
      report(message, true)
      return
    }
    let path = port
    let src = card
    let e = useE
    let u = useU
    guard !path.isEmpty else {
      report(
        tr(
          "Подключите считыватель и обновите список устройств",
          "Connect the reader and refresh the device list"), true)
      return
    }
    busy = true
    report(
      [
        tr("Подключение…", "Connecting…"),
        tr("Чтение EPC, TID и USER…", "Reading EPC, TID and USER…"),
        tr("Проверка целевой метки…", "Checking target tag…"),
        tr(
          "Запись и контрольное чтение. Не двигайте метку.",
          "Writing and verifying. Keep the tag still."),
      ][op])
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let r = try Reader(path)
        let response = try r.info()
        guard isCompatibleReader(response) else {
          throw Fault(tr("Устройство сменилось", "The device changed"))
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
            report(tr("Модуль подключён", "Reader connected"))
            return
          }
          if op == 2 {
            target = s
            report(tr("Сверьте TID и подтвердите запись", "Check the TID and confirm the write"))
            return
          }
          if op == 1, let t = s.tid { s.name = tr("Метка · ", "Tag · ") + String(t.hex.suffix(8)) }
          if op == 1 {
            draftName =
              cards.first { $0.epc == s.epc && ($0.tid == nil || $0.tid == s.tid) }?.name ?? s.name
            draft = s
            report(tr("Метка прочитана", "Tag read"))
            return
          }
          if op == 3 {
            receipt = .verified(epc: s.epc.hex, user: u)
            report(
              tr(
                "Запись подтверждена контрольным чтением", "Write verified by reading back the tag")
            )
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
      Section(tr("Снимки · \(filtered.count)", "Snapshots · \(filtered.count)")) {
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
      text: $query, placement: .sidebar, prompt: tr("Название, EPC или TID", "Name, EPC or TID")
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
                ? (searching ? tr("Поиск…", "Searching…") : tr("Нет считывателя", "No reader"))
                : (devices.count > 1
                  ? tr("Считыватель · ", "Reader · ") + String(active?.id.prefix(8) ?? "")
                  : tr("Считыватель подключён", "Reader connected"))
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
      Text(tr("Считыватели", "Readers")).font(.headline)
      if devices.isEmpty {
        Text(
          tr(
            "Не найден совместимый UHF-считыватель. Проверьте USB и питание.",
            "No compatible UHF reader found. Check USB and power.")
        ).foregroundStyle(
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
      Button(tr("Обновить", "Refresh"), systemImage: "arrow.clockwise") { refresh(true) }.disabled(
        searching)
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
        Picker(tr("Раздел", "Section"), selection: $tab) {
          Text(tr("Данные", "Data")).tag(0)
          Text(tr("Память USER", "USER memory")).tag(1)
          Text(tr("Сравнить", "Compare")).tag(2)
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
        switch tab {
        case 1:
          if let bytes = a.user, !bytes.isEmpty {
            HStack {
              Text(a.capacity).font(.headline)
              Spacer()
              Button(tr("Изменить копию…", "Edit a copy…")) { editing = a }
            }
            Dump(data: bytes)
          } else {
            ContentUnavailableView(
              a.user == nil
                ? tr("Нет данных USER", "USER not read")
                : tr("Нет доступной памяти USER", "No available USER memory"),
              systemImage: "memorychip",
              description: Text(
                a.user == nil
                  ? tr(
                    "Считайте метку заново, чтобы проверить память.",
                    "Scan the tag again to check its memory.")
                  : tr(
                    "При чтении метка не вернула ни одного слова USER.",
                    "The tag returned no USER memory words.")))
          }
        case 2: compare(a)
        default:
          BankSheet(s: a) { report($0 + tr(" скопирован", " copied")) }
          if let n = a.note { Label(n, systemImage: "info.circle").foregroundStyle(.secondary) }
        }
      }.frame(maxWidth: 810, alignment: .leading).padding(30).frame(maxWidth: .infinity)
    }
  }
  @ViewBuilder func compare(_ s: Snapshot) -> some View {
    if cards.count < 2 {
      Text(tr("Считайте или импортируйте вторую метку.", "Scan or import a second tag."))
    } else {
      Picker(tr("Сравнить с", "Compare with"), selection: $other) {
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
              Text(
                delta.isEmpty
                  ? tr("Совпадает", "Match")
                  : tr("Различий в байтах: \(delta.count)", "Different bytes: \(delta.count)")
              )
              .foregroundStyle(delta.isEmpty ? Color.secondary : Color.orange)
            }
            if !delta.isEmpty { Dump(data: a, against: v) }
          } else {
            Text(key + tr(" · недостаточно данных", " · insufficient data")).foregroundStyle(
              .secondary)
          }
        }
      }
    }
  }
  func writer(_ a: Snapshot) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(tr("Запись на метку", "Write to tag")).font(.title.bold())
      Text(tr("Источник: ", "Source: ") + a.name).font(.headline)
      Toggle("EPC   ·   " + a.epc.hex, isOn: $useE)
      Toggle("USER   ·   " + a.capacity, isOn: $useU).disabled(a.user?.isEmpty != false)
      Text(
        tr(
          "TID и PC не меняются. Если USER на цели больше, остаток сохранится.",
          "TID and PC are unchanged. Extra USER memory on the target is preserved.")
      ).foregroundStyle(
        .secondary)
      Divider()
      Label(
        tr(
          "Уберите оригинал и поднесите только целевую метку.",
          "Remove the original and place only the target near the antenna."),
        systemImage: "wave.3.right"
      ).font(
        .headline)
      Text(
        tr(
          "Сначала проверим совместимость и покажем изменения. Без подтверждения запись не начнётся.",
          "Check compatibility and review the changes before writing."))
      if busy {
        ProgressView(status).controlSize(.small)
      } else if failed || active == nil {
        Text(active == nil ? tr("Подключите считыватель", "Connect a reader") : status)
          .foregroundStyle(.orange)
      }
      HStack {
        Button(tr("Отмена", "Cancel")) { writing = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(tr("Проверить метку", "Check target")) { run(2) }.buttonStyle(.borderedProminent)
          .disabled(
            active == nil || searching || (!useE && !useU))
      }
    }.padding(26).frame(width: 530).disabled(busy).interactiveDismissDisabled(busy)
  }
  @ToolbarContentBuilder var actions: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      Button(tr("Считать", "Scan"), systemImage: "wave.3.right") { run(1) }.labelStyle(
        .titleAndIcon
      )
      .buttonStyle(.glassProminent).keyboardShortcut("r").disabled(
        active == nil || searching || !ready
      ).help(tr("Считать метку (⌘R)", "Scan tag (⌘R)"))
    }.sharedBackgroundVisibility(.hidden)
    ToolbarItem(placement: .primaryAction) {
      Button(tr("Записать…", "Write…"), systemImage: "square.and.arrow.down.on.square") {
        useE = true
        useU = false
        failed = false
        receipt = nil
        writing = true
      }.labelStyle(.titleAndIcon).disabled(card == nil || active == nil)
    }
    ToolbarItem {
      Menu(tr("Действия", "Actions"), systemImage: "ellipsis") {
        if let a = card {
          Button(tr("Переименовать…", "Rename…"), systemImage: "pencil") {
            title = a.name
            rename = true
          }
          Button(tr("Экспорт дампа…", "Export dump…"), systemImage: "square.and.arrow.up") {
            export(a)
          }
          .keyboardShortcut("e")
        }
        Button(tr("Импорт дампа…", "Import dump…"), systemImage: "square.and.arrow.down") {
          restore()
        }.disabled(!ready)
        Picker(tr("Язык интерфейса", "Interface language"), selection: $language) {
          Text("English").tag("en")
          Text("Русский").tag("ru")
        }
        Button(tr("Проверить подключение", "Check connection"), systemImage: "arrow.clockwise") {
          refresh(true)
        }
        Divider()
        Button(tr("Удалить снимок…", "Delete snapshot…"), systemImage: "trash", role: .destructive)
        { remove = true }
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
            tr("Считайте первую метку", "Scan your first tag"), systemImage: "wave.3.right",
            description: Text(
              tr(
                "Поднесите метку и нажмите ⌘R или импортируйте дамп через меню «…».",
                "Place a tag near the antenna and press ⌘R, or import a dump from the … menu.")))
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
          if active == nil {
            Button(tr("Найти считыватель", "Find reader")) { refresh(true) }.disabled(searching)
          }
        }.padding(.horizontal, 24).padding(.vertical, 12)
      }.navigationTitle(tab == 2 ? tr("Сравнение", "Comparison") : tr("Библиотека", "Library"))
        .toolbar { actions }
    }
    .disabled(busy).onAppear { load() }.onChange(of: selected) { _, _ in reset() }.onReceive(
      Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    ) { _ in refresh() }
    .sheet(item: $draft) { a in
      VStack(alignment: .leading, spacing: 16) {
        Label(
          a.note == nil
            ? tr("Метка прочитана", "Tag read") : tr("Метка считана частично", "Partial tag read"),
          systemImage: a.note == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        ).font(.title.bold()).foregroundStyle(a.note == nil ? Color.primary : Color.orange)
        Text(a.chip).foregroundStyle(.secondary)
        BankSheet(s: a) { _ in }
        if let n = a.note {
          VStack(alignment: .leading, spacing: 6) {
            Text(n).fontWeight(.medium)
            Text(
              tr(
                "Оставьте одну метку, поднесите её ближе и повторите чтение. Несчитанные банки не будут сохранены.",
                "Leave one tag near the antenna and scan again. Unread banks won’t be saved.")
            ).foregroundStyle(.secondary)
          }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
            .orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
        }
        TextField(tr("Название снимка", "Snapshot name"), text: $draftName).textFieldStyle(
          .roundedBorder
        ).controlSize(
          .large)
        if failed { Text(status) }
        HStack {
          Button(tr("Не сохранять", "Discard")) {
            draft = nil
            report(tr("Снимок не сохранён", "Snapshot discarded"))
          }.keyboardShortcut(.cancelAction)
          Spacer()
          if a.note != nil {
            Button(tr("Повторить чтение", "Scan again")) {
              draft = nil
              run(1)
            }
            .keyboardShortcut(.defaultAction).disabled(active == nil || searching)
          }
          Button(
            a.note == nil
              ? tr("Сохранить в библиотеку", "Save to library")
              : tr("Сохранить частично", "Save partial")
          ) {
            var item = a
            item.name = draftName
            add(item)
            if !failed {
              draft = nil
              report(tr("Снимок сохранён", "Snapshot saved"))
            }
          }.keyboardShortcut(a.note == nil ? .defaultAction : nil).disabled(
            draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }.padding(26).frame(width: 560)
    }
    .sheet(item: $editing) { s in Editor(s: s) { add($0) } }
    .alert(tr("Название снимка", "Snapshot name"), isPresented: $rename) {
      TextField(tr("Название", "Name"), text: $title)
      Button(tr("Отмена", "Cancel"), role: .cancel) {}
      Button(tr("Сохранить", "Save")) {
        var a = cards
        if let i = a.firstIndex(where: { $0.id == selected }) {
          a[i].name = title
          store(a, selected)
        }
      }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .alert(
      tr("Удалить снимок из библиотеки?", "Delete snapshot from the library?"), isPresented: $remove
    ) {
      Button(tr("Отмена", "Cancel"), role: .cancel) {}
      Button(tr("Удалить", "Delete"), role: .destructive) {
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
              Button(tr("Проверить заново", "Check again")) {
                self.receipt = nil
                failed = false
              }
            }
            Spacer()
            Button(tr("Готово", "Done")) { writing = false }.keyboardShortcut(.defaultAction)
          }
        }.padding(26).frame(width: 530)
      } else if let a = card {
        writer(a)
          .alert(
            tr("Перезаписать физическую метку?", "Overwrite this tag?"),
            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
            presenting: target
          ) { d in
            Button(tr("Отмена", "Cancel"), role: .cancel) {
              report(tr("Запись отменена", "Write canceled"))
            }
            Button(tr("Записать", "Write"), role: .destructive) {
              target = nil
              run(3, d)
            }
          } message: { d in
            Text(
              tr("Источник: ", "Source: ") + a.name + tr("\nЦель TID: ", "\nTarget TID: ")
                + (d.tid?.hex ?? "—") + "\nEPC: " + d.epc.hex + "\n"
                + (useE ? tr("Новый EPC: ", "New EPC: ") + (card?.epc.hex ?? "—") + "\n" : "")
                + (useU
                  ? tr(
                    "USER: заменить первые \(card?.user?.count ?? 0) байт\n",
                    "USER: replace first \(card?.user?.count ?? 0) bytes\n") : "")
                + tr(
                  "Прерывание может оставить частично записанные данные.",
                  "Interrupting the operation can leave the tag partially written."))
          }
      }
    }
  }
}
