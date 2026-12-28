import SwiftUI

struct Dump: View {
  let data: Bytes
  var against: Bytes? = nil
  func line(_ d: Bytes, _ i: Int, _ ref: Bytes?) -> Text {
    var s = AttributedString("")
    for j in i..<(i + 16) {
      let present = j < d.count
      let changed = ref.map { j < $0.count ? (!present || d[j] != $0[j]) : present } ?? false
      var a = AttributedString(present ? [d[j]].hex : changed ? "··" : "  ")
      if changed {
        a.backgroundColor = Color.orange.opacity(0.32)
        a.font = Font.system(size: 12, weight: .bold, design: .monospaced)
      }
      s += a
      s += AttributedString(" ")
    }
    return Text(s)
  }
  var body: some View {
    ScrollView(.horizontal) {
      LazyVStack(alignment: .leading, spacing: 8) {
        if against != nil {
          Text(
            tr(
              "А — выбранный снимок   Б — второй снимок",
              "A — selected snapshot   B — second snapshot")
          ).foregroundStyle(.secondary)
        } else {
          Text(
            tr(
              "АДРЕС   00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F  ASCII",
              "OFFSET  00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F  ASCII")
          ).foregroundStyle(
            .secondary)
        }
        ForEach(
          Array(stride(from: 0, to: max(data.count, against?.count ?? 0), by: 16)), id: \.self
        ) { i in
          HStack(spacing: 0) {
            Text(String(format: "%04X  ", i)).foregroundStyle(.secondary)
            Text(against == nil ? "  " : tr("А ", "A "))
            line(data, i, against)
            if against == nil {
              Text(
                " "
                  + String(
                    data.dropFirst(i).prefix(16).map {
                      (32...126).contains($0) ? Character(UnicodeScalar($0)) : "."
                    })
              ).foregroundStyle(.secondary)
            }
          }
          if let b = against {
            HStack(spacing: 0) {
              Text(tr("      Б ", "      B "))
              line(b, i, data)
            }
          }
        }
      }.font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(12)
    }.background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
  }
}
struct Editor: View {
  let s: Snapshot
  let save: (Snapshot) -> Void
  @Environment(\.dismiss) var dismiss
  @State var mode = 0
  @State var text = ""
  var parsed: Bytes? { try? (mode == 0 ? parse(text) : ascii(text)) }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(tr("Редактор USER", "USER editor")).font(.title2.bold())
      Text(
        tr(
          "Изменения сохраняются в новый снимок. Метка не изменится.",
          "Changes are saved to a new snapshot, not to the tag."))
      Picker(
        tr("Формат", "Format"),
        selection: Binding(
          get: { mode },
          set: { v in
            if let d = parsed {
              mode = v
              text = v == 0 ? formatted(d) : escaped(d)
            }
          })
      ) {
        Text("HEX").tag(0)
        Text("ASCII").tag(1)
      }.pickerStyle(.segmented).disabled(parsed == nil)
      Text(
        mode == 0
          ? tr(
            "Две цифры на байт, пробелы и переносы не учитываются.",
            "Two hex digits per byte. Spaces and line breaks are ignored.")
          : tr(
            "Непечатные байты: \\x00. Обратная косая черта: \\x5C.",
            "Non-printing bytes: \\x00. Backslash: \\x5C.")
      ).foregroundStyle(.secondary)
      TextEditor(text: $text).font(.system(.body, design: .monospaced)).disableAutocorrection(true)
        .frame(height: 240)
      HStack {
        Text(
          parsed.map {
            tr(
              "\($0.count) из \(s.user?.count ?? 0) байт",
              "\($0.count) of \(s.user?.count ?? 0) bytes")
          } ?? tr("Неверный формат", "Invalid format")
        )
        .foregroundStyle(parsed?.count == s.user?.count ? Color.secondary : Color.orange)
        Spacer()
        Button(tr("Отмена", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(tr("Сохранить копию", "Save a copy")) {
          var c = s
          c.name += tr(" · копия", " · copy")
          c.user = parsed
          save(c)
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(
          parsed?.count != s.user?.count || parsed == s.user)
      }
    }.padding(24).frame(width: 630).onAppear { text = formatted(s.user ?? []) }
  }
  func formatted(_ d: Bytes) -> String {
    d.enumerated().map {
      ($0.offset == 0 ? "" : $0.offset % 16 == 0 ? "\n" : " ") + [$0.element].hex
    }.joined()
  }
}
