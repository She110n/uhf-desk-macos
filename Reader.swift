import Darwin
import Foundation

func single(_ ids: [Bytes]) throws -> Bytes {
  guard let first = ids.first else {
    throw Fault(
      tr("Метка не найдена. Поднесите её к антенне.", "No tag found. Place it near the antenna."))
  }
  guard Set(ids).count == 1 else {
    throw Fault(
      tr(
        "В поле несколько EPC. Оставьте только одну метку.",
        "Multiple EPCs detected. Leave only one tag near the antenna."))
  }
  guard ids.count >= 3 else {
    throw Fault(tr("Слабый сигнал. Поднесите метку ближе.", "Weak signal. Move the tag closer."))
  }
  return first
}
func plan(_ old: Bytes, _ new: Bytes) throws -> (mask: Bytes, data: Bytes) {
  guard old != new else {
    throw Fault(
      tr("EPC уже совпадает. Запись не нужна.", "EPC already matches. No write is needed."))
  }
  guard old.count == new.count, !old.isEmpty, old.count <= 30, old.count % 2 == 0 else {
    throw Fault(
      tr(
        "Для записи нужны EPC одинаковой длины, до 240 бит.",
        "Both EPCs must have the same length, up to 240 bits."))
  }
  return (
    [1, 0, 0, 0, 32, UInt8(old.count * 8), 0] + old,
    [0, 0, 0, 0, 1, 0, 2, 0, UInt8(new.count / 2)] + new
  )
}
func splitFrames(_ data: Bytes) throws -> [Bytes] {
  var rest = data[...]
  var result = [Bytes]()
  while !rest.isEmpty {
    guard rest.count >= 7 else {
      throw Fault(tr("Неполный ответ модуля", "Incomplete reader response"))
    }
    let n = 7 + 256 * Int(rest[rest.startIndex + 3]) + Int(rest[rest.startIndex + 4])
    let part = Bytes(rest.prefix(n))
    try check(part)
    result.append(part)
    rest = rest.dropFirst(n)
  }
  return result
}
struct WriteUnconfirmed: LocalizedError {
  var errorDescription: String? {
    tr("0x10: нет подтверждения от метки", "0x10: tag did not acknowledge the write")
  }
}
final class Reader {
  let fd: Int32
  init(_ path: String) throws {
    let h = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
    guard h >= 0 else {
      throw Fault(
        tr(
          "Порт недоступен. Проверьте USB и закройте другие программы чтения.",
          "Port unavailable. Check USB and close other reader apps."))
    }
    var t = termios()
    guard ioctl(h, TIOCEXCL) == 0, tcgetattr(h, &t) == 0 else {
      close(h)
      throw Fault(tr("Порт занят или недоступен", "Port is busy or unavailable"))
    }
    cfmakeraw(&t)
    t.c_cflag = tcflag_t(CLOCAL | CREAD | CS8)
    cfsetspeed(&t, speed_t(B115200))
    guard tcsetattr(h, TCSANOW, &t) == 0 else {
      close(h)
      throw Fault(tr("Ошибка настройки порта", "Could not configure the port"))
    }
    fd = h
    tcflush(h, TCIOFLUSH)
  }
  deinit { close(fd) }
  func ask(_ cmd: UInt8, _ payload: Bytes = []) throws -> Bytes {
    let out = frame(cmd, payload)
    guard out.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, out.count) }) == out.count else {
      throw Fault(tr("Ошибка передачи USB", "USB transmission failed"))
    }
    let end = ProcessInfo.processInfo.systemUptime + (cmd == 0x49 ? 3 : 1)
    var f = Bytes()
    var buf = Bytes(repeating: 0, count: 512)
    while ProcessInfo.processInfo.systemUptime < end {
      let n = Darwin.read(fd, &buf, 512)
      if n < 0 && errno != EAGAIN && errno != EINTR {
        throw Fault(tr("Потеряна связь с модулем", "Reader disconnected"))
      }
      if n <= 0 {
        usleep(4000)
        continue
      }
      f += buf.prefix(n)
      while !f.isEmpty && f.first != 187 { f.removeFirst() }
      if f.count < 5 { continue }
      let size = 7 + Int(f[3]) * 256 + Int(f[4])
      if f.count < size { continue }
      if cmd == 34 {
        usleep(40000)
        let extra = Darwin.read(fd, &buf, 512)
        if extra > 0 { f += buf.prefix(extra) }
        let parts = try splitFrames(f)
        if parts.count > 1 {
          let ids = try parts.map(inventory)
          if Set(ids).count > 1 {
            throw Fault(
              tr(
                "В поле несколько EPC. Оставьте только одну метку.",
                "Multiple EPCs detected. Leave only one tag near the antenna."))
          }
          f = parts[0]
        }
      } else {
        try check(f)
      }
      if f[2] == 255 && f.count >= 8 {
        if cmd == 57 { return f }
        if cmd == 73 && f[5] == 0x10 { throw WriteUnconfirmed() }
        if cmd == 34 && f[5] == 21 { return [] }
        throw Fault(
          tr("Ошибка модуля 0x", "Reader error 0x") + [f[5]].hex
            + tr(". Проверьте метку и права записи.", ". Check the tag and its write permissions."))
      }
      guard f[2] == cmd, f[1] == (cmd == 34 ? 2 : 1) else {
        throw Fault(tr("Неожиданный ответ модуля", "Unexpected reader response"))
      }
      return f
    }
    throw Fault(
      tr(
        "Нет ответа YRM1001. Проверьте порт и питание.",
        "No response from the reader. Check the port and power."))
  }
  func info() throws -> String {
    let a = try ask(3, [0])
    guard a.count > 8, a[5] == 0 else { throw Fault(tr("Неизвестный модуль", "Unknown reader")) }
    return String(decoding: a.dropFirst(6).dropLast(2), as: UTF8.self)
  }
  func set(_ c: UInt8, _ d: Bytes) throws {
    guard try ask(c, d) == frame(c, [0], 1) else {
      throw Fault(tr("Модуль не подтвердил выбор метки", "Reader did not confirm tag selection"))
    }
  }
  func scan() throws -> Bytes {
    try set(18, [1])
    var ids = [Bytes]()
    for i in 0..<20 {
      let f = try ask(34)
      if !f.isEmpty { ids.append(try inventory(f)) }
      if i >= 7 && (ids.count >= 3 || ids.isEmpty) { break }
      usleep(35000)
    }
    return try single(ids)
  }
  func program(_ old: Bytes, _ new: Bytes) throws {
    let p = try plan(old, new)
    guard try scan() == old else {
      throw Fault(
        tr("Целевая метка изменилась. Запись отменена.", "Target changed. Write canceled."))
    }
    defer { try? set(18, [1]) }
    try set(12, p.mask)
    try set(18, [2])
    do {
      let ack = try ask(73, p.data)
      guard ack.count == new.count + 11, Int(ack[5]) == new.count + 2, ack[ack.count - 3] == 0
      else { throw Fault(tr("Нет подтверждения записи", "Write not acknowledged")) }
      guard try scan() == new else {
        throw Fault(tr("Прочитанный EPC отличается", "EPC does not match"))
      }
    } catch {
      throw Fault(
        tr(
          "Запись не подтверждена. \(error.localizedDescription) Считайте метку заново.",
          "Write could not be verified. \(error.localizedDescription) Scan the tag again."))
    }
  }
}
