import SwiftUI

struct TagArt: View {
  let value: Bytes
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 13).fill(
        .linearGradient(
          colors: [Color(red: 0.08, green: 0.73, blue: 1), .blue, .indigo], startPoint: .topLeading,
          endPoint: .bottomTrailing))
      VStack(alignment: .leading) {
        HStack {
          Image(systemName: "wave.3.right").font(.title2.bold())
          Spacer()
          Text("UHF").font(.caption.bold())
        }
        Spacer()
        Text(String(value.hex.suffix(8))).font(.system(.body, design: .monospaced).bold())
      }.padding(13).foregroundStyle(.white)
    }.overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.28))).shadow(
      color: .blue.opacity(0.16), radius: 6, y: 4)
  }
}
struct BankSheet: View {
  let s: Snapshot
  let copied: (String) -> Void
  var body: some View {
    VStack(spacing: 0) {
      ForEach(s.banks.indices, id: \.self) { i in
        let (k, v) = s.banks[i]
        if i > 0 { Divider() }
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 4) {
            Text(
              [
                tr("Идентификатор · EPC", "Identifier · EPC"),
                tr("Управление · PC", "Control · PC"), tr("Чип · TID", "Chip · TID"),
                tr("Память · USER", "Memory · USER"),
              ][i]
            ).font(
              .callout
            ).foregroundStyle(.secondary)
            Text(k == "USER" ? s.capacity : v?.hex ?? tr("Не считано", "Not read")).font(
              .system(size: 14, weight: .medium, design: .monospaced)
            ).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          if let v, !v.isEmpty {
            if k != "USER" {
              Text(tr("\(v.count*8) бит", "\(v.count*8) bits")).foregroundStyle(.secondary)
            }
            Button(tr("Копировать", "Copy"), systemImage: "doc.on.doc") {
              copyText(v.hex)
              copied(k)
            }.buttonStyle(.borderless).labelStyle(.iconOnly).help(tr("Копировать ", "Copy ") + k)
          }
        }.padding(.vertical, 12)
      }
    }.padding(.horizontal, 17).background(
      Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16)
    ).overlay(RoundedRectangle(cornerRadius: 16).stroke(.quaternary))
  }
}
