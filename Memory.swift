import Foundation

struct Snapshot: Codable, Identifiable {
  var uuid: UUID? = UUID()
  var name: String
  var epc: Bytes
  var date: Double = Date().timeIntervalSince1970
  var tid: Bytes?
  var pc: Bytes?
  var user: Bytes?
  var note: String?
  var id: String { uuid?.uuidString ?? epc.hex + String(date) }
  var chip: String {
    switch tid?.prefix(4).hexString {
    case "E2806890", "E2806810": return "NXP · UCODE 7"
    case "E2803821": return "Alien · Higgs-9"
    default:
      return tid == nil
        ? tr("Без данных TID", "TID not read") : tr("Неизвестный чип", "Unknown chip")
    }
  }
  var capacity: String {
    guard let u = user else { return tr("Нет данных", "Not read") }
    return u.isEmpty
      ? tr("Не обнаружена", "Not detected")
      : tr("\(u.count) байт · \(u.count*8) бит", "\(u.count) bytes · \(u.count*8) bits")
  }
  var banks: [(String, Bytes?)] { [("EPC", epc), ("PC", pc), ("TID", tid), ("USER", user)] }
}
extension ArraySlice where Element == UInt8 { var hexString: String { Bytes(self).hex } }
func parse(_ t: String) throws -> Bytes {
  let s = t.filter { !$0.isWhitespace }
  guard s.allSatisfy({ $0.isHexDigit }), s.count % 2 == 0 else {
    throw Fault(tr("Нужны пары символов 0–9, A–F", "Use pairs of digits 0–9 or A–F"))
  }
  var data = Bytes()
  var pair = ""
  for c in s {
    pair.append(c)
    if pair.count == 2 {
      guard let b = UInt8(pair, radix: 16) else { throw Fault(tr("Неверный HEX", "Invalid HEX")) }
      data.append(b)
      pair = ""
    }
  }
  return data
}
func escaped(_ d: Bytes) -> String {
  d.map { (32...126).contains($0) && $0 != 92 ? String(UnicodeScalar($0)) : "\\x" + [$0].hex }
    .joined()
}
func ascii(_ s: String) throws -> Bytes {
  var rest = s[...]
  var d = Bytes()
  while let c = rest.popFirst() {
    if c == "\\" {
      guard rest.popFirst() == "x", rest.count >= 2, let b = UInt8(rest.prefix(2), radix: 16) else {
        throw Fault(tr("Пример кода байта: \\x00", "Example byte escape: \\x00"))
      }
      d.append(b)
      rest = rest.dropFirst(2)
    } else {
      guard let v = c.asciiValue else {
        throw Fault(tr("Допустим только ASCII или код \\xHH", "Use ASCII or a \\xHH escape"))
      }
      d.append(v)
    }
  }
  return d
}
func diff(_ a: Bytes, _ b: Bytes) -> [Int] {
  (0..<max(a.count, b.count)).filter { $0 >= a.count || $0 >= b.count || a[$0] != b[$0] }
}
func measure(_ read: (Int, Int) throws -> Bytes?) throws -> Bytes {
  var data = Bytes()
  var n = 16
  while data.count <= 4096 {
    if let d = try read(data.count / 2, n) {
      guard d.count == 2 * n else {
        throw Fault(tr("Неполный ответ USER", "Incomplete USER response"))
      }
      data += d
    } else if n == 1 {
      return data
    } else {
      n /= 2
    }
  }
  throw Fault(tr("USER превышает предел 4096 байт", "USER exceeds the 4096-byte limit"))
}
struct Job {
  let bank: UInt8
  let offset: Int
  let bytes: Bytes
}
func changes(_ src: Snapshot, _ dst: Snapshot, _ epc: Bool, _ user: Bool) throws -> [Job] {
  guard dst.tid?.count == 12 else {
    throw Fault(tr("Для выбора цели нужен 96-битный TID", "Target selection requires a 96-bit TID"))
  }
  var jobs = [Job]()
  if user {
    guard let a = src.user, !a.isEmpty, a.count % 2 == 0, let b = dst.user, b.count >= a.count
    else {
      throw Fault(
        tr(
          "Недостаточно доступной памяти USER на цели",
          "Not enough accessible USER memory on the target"))
    }
    for i in stride(from: 0, to: a.count, by: 16) {
      let end = min(i + 16, a.count)
      if a[i..<end] != b[i..<end] {
        jobs.append(Job(bank: 3, offset: i / 2, bytes: Bytes(a[i..<end])))
      }
    }
  }
  if epc && src.epc != dst.epc {
    _ = try plan(dst.epc, src.epc)
    for i in stride(from: 0, to: src.epc.count, by: 2)
    where src.epc[i..<i + 2] != dst.epc[i..<i + 2] {
      jobs.append(Job(bank: 1, offset: 2 + i / 2, bytes: Bytes(src.epc[i..<i + 2])))
    }
  }
  guard !jobs.isEmpty else {
    throw Fault(
      tr("Данные уже совпадают. Запись не нужна.", "Data already matches. No write is needed."))
  }
  return jobs
}
func word(_ v: Int) -> Bytes { [UInt8(v >> 8), UInt8(v & 255)] }
extension Reader {
  func block(_ id: Bytes, _ bank: UInt8, _ a: Int, _ n: Int) throws -> Bytes? {
    let req: Bytes = [0, 0, 0, 0, bank] + word(a) + word(n)
    for _ in 0..<12 {
      let f = try ask(57, req)
      if f[2] == 255 {
        if f[5] == 9 && n > 1 && bank == 3 {
          Thread.sleep(forTimeInterval: 0.1)
          continue
        }
        if f[5] == 9 {
          Thread.sleep(forTimeInterval: 0.06)
          continue
        }
        if f[5] == 163 && f.count == id.count + 11 && Bytes(f[9..<(9 + id.count)]) == id {
          return nil
        }
        throw Fault(tr("Ошибка чтения 0x", "Read error 0x") + [f[5]].hex)
      }
      guard f.count == 10 + id.count + 2 * n, Int(f[5]) == id.count + 2,
        Bytes(f[8..<(8 + id.count)]) == id
      else {
        throw Fault(tr("Ответ другой метки или неверная длина", "Wrong tag or response length"))
      }
      return Bytes(f.dropLast(2).suffix(n * 2))
    }
    throw Fault(
      tr(
        "Нет устойчивого ответа. Поднесите метку ближе.", "Unstable response. Move the tag closer.")
    )
  }
  func selectTID(_ t: Bytes) throws {
    try set(12, [2, 0, 0, 0, 0, UInt8(t.count * 8), 0] + t)
    try set(18, [2])
  }
  func inspect(includeUser: Bool = true) throws -> Snapshot {
    let id = try scan()
    defer { try? set(18, [1]) }
    var s = Snapshot(name: tr("Метка ", "Tag ") + String(id.hex.suffix(6)), epc: id)
    do {
      s.pc = try block(id, 1, 1, 1)
      s.tid = try block(id, 2, 0, 6)
      if s.tid == nil { s.tid = try block(id, 2, 0, 2) }
      if let t = s.tid, t.count == 12 {
        try selectTID(t)
        guard try block(id, 2, 0, 6) == t else {
          throw Fault(tr("Не удалось подтвердить TID", "Could not verify TID"))
        }
      }
      if includeUser { s.user = try measure { try block(id, 3, $0, $1) } }
    } catch { s.note = error.localizedDescription }
    return s
  }
  func transfer(_ src: Snapshot, _ dst: Snapshot, _ epc: Bool, _ user: Bool) throws -> Snapshot {
    let jobs = try changes(src, dst, epc, user)
    let fresh = try inspect(includeUser: user)
    guard let t = dst.tid, fresh.epc == dst.epc, fresh.tid == t, !user || fresh.user == dst.user
    else {
      throw Fault(
        tr(
          "Цель или данные изменились. Проверьте метку заново.",
          "Target or data changed. Check the target again."))
    }
    defer { try? set(18, [1]) }
    try selectTID(t)
    var id = dst.epc
    var expected = dst.user
    do {
      for job in jobs {
        for delta in stride(from: 0, to: job.bytes.count, by: 2) {
          let j = Job(
            bank: job.bank, offset: job.offset + delta / 2,
            bytes: Bytes(job.bytes[delta..<delta + 2]))
          let index = (j.offset - (j.bank == 1 ? 2 : 0)) * 2
          let before = j.bank == 1 ? id : expected ?? []
          guard before.count >= index + 2 else {
            throw Fault(tr("Недоступный адрес", "Address unavailable"))
          }
          let prior = Bytes(before[index..<index + 2])
          if prior == j.bytes { continue }
          var next = id
          if j.bank == 1 { next.replaceSubrange(index..<index + 2, with: j.bytes) }
          let prefix: Bytes = [0, 0, 0, 0, j.bank] + word(j.offset) + word(1)
          var verified = false
          for attempt in 0..<3 {
            guard try block(id, 2, 0, 6) == t else {
              throw Fault(tr("TID изменился", "TID changed"))
            }
            if j.bank == 3 {
              guard try block(id, 3, j.offset, 1) == prior else {
                throw Fault(tr("USER изменился", "USER memory changed"))
              }
            }
            Thread.sleep(forTimeInterval: 0.12)
            do {
              let ack = try ask(73, prefix + j.bytes)
              guard ack.count == id.count + 11, ack[ack.count - 3] == 0 else {
                throw Fault(tr("Некорректное подтверждение", "Invalid acknowledgement"))
              }
            } catch is WriteUnconfirmed {
              Thread.sleep(forTimeInterval: 0.18 * Double(attempt + 1))
            }
            // Read the actual EPC from the TID response, even after a lost ACK.
            var actual: Bytes?
            for _ in 0..<12 {
              Thread.sleep(forTimeInterval: 0.10)
              let f = try ask(57, [0, 0, 0, 0, 2, 0, 0, 0, 6])
              if f[2] == 255 && f[5] == 9 { continue }
              guard f[2] == 57, f.count == 22 + id.count, Int(f[5]) == id.count + 2,
                Bytes(f.dropLast(2).suffix(12)) == t
              else { throw Fault(tr("Не удалось подтвердить TID", "Could not verify TID")) }
              actual = Bytes(f[8..<8 + id.count])
              break
            }
            guard let observed = actual, observed == id || observed == next else {
              throw Fault(
                tr(
                  "Не удалось сверить EPC. Повторите чтение.",
                  "Could not verify EPC. Scan the tag again."))
            }
            guard let value = try block(observed, j.bank, j.offset, 1) else {
              throw Fault(tr("Нет доступа к слову", "Cannot access this word"))
            }
            if observed == next && value == j.bytes {
              verified = true
              break
            }
            guard observed == id, value == prior else {
              throw Fault(
                tr("Содержимое изменилось непредвиденно", "Tag contents changed unexpectedly"))
            }
            try selectTID(t)
          }
          guard verified else {
            throw Fault(
              tr(
                "Слово \(j.offset) не записано за 3 попытки. Проверьте питание и положение метки.",
                "Could not write word \(j.offset) after 3 tries. Check power and tag placement."))
          }
          id = next
          if j.bank == 3 { expected?.replaceSubrange(index..<index + 2, with: j.bytes) }
        }
      }
      let result = try inspect(includeUser: user)
      guard result.epc == id, result.tid == t, !user || result.user == expected else {
        throw Fault(tr("Не удалось сверить результат", "Could not verify the result"))
      }
      return result
    } catch {
      throw Fault(
        tr(
          "Возможна частичная запись. \(error.localizedDescription) Считайте метку повторно.",
          "A partial write is possible. \(error.localizedDescription) Scan the tag again."))
    }
  }
}
