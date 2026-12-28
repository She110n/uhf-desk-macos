import Darwin
import Foundation

// Use the app preference even when hardware work runs off the main thread.
func tr(_ russian: String, _ english: String) -> String {
  UserDefaults.standard.string(forKey: "interfaceLanguage") == "ru" ? russian : english
}

typealias Bytes = [UInt8]
struct Fault: LocalizedError {
  let message: String
  init(_ m: String) { message = m }
  var errorDescription: String? { message }
}
extension Array where Element == UInt8 {
  var hex: String { map { String(format: "%02X", $0) }.joined() }
  var sum: UInt8 { reduce(0, &+) }
}
func frame(_ cmd: UInt8, _ data: Bytes, _ kind: UInt8 = 0) -> Bytes {
  let body: Bytes = [kind, cmd, UInt8(data.count / 256), UInt8(data.count % 256)] + data
  return [187] + body + [body.sum, 126]
}
func check(_ f: Bytes) throws {
  guard f.count >= 7, f[0] == 187, f.last == 126, Int(f[3]) * 256 + Int(f[4]) == f.count - 7,
    Bytes(f.dropFirst().dropLast(2)).sum == f[f.count - 2]
  else {
    throw Fault(
      tr("Повреждён ответ модуля. Повторите чтение.", "Corrupt reader response. Scan again."))
  }
}
func inventory(_ f: Bytes) throws -> Bytes {
  try check(f)
  guard f.count >= 14, f[1] == 2, f[2] == 34, Int(f[6] >> 3) * 2 == f.count - 12 else {
    throw Fault(tr("Некорректная длина EPC", "Invalid EPC length"))
  }
  return Bytes(f.dropFirst(8).dropLast(4))
}
