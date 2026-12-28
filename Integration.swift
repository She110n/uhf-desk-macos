import Foundation

@main struct Exercise {
  static func main() throws {
    let path = CommandLine.arguments[1]
    guard path.hasPrefix("/dev/ttys") else { exit(2) }
    let r = try Reader(path)
    precondition(isCompatibleReader(try! r.info()))
    let a = try r.inspect()
    guard a.user?.count == 86 else {
      print(a)
      exit(3)
    }
    var b = a
    b.epc[10] ^= 1
    b.user?[85] = 45
    let result = try r.transfer(b, a, true, true)
    precondition(result.epc == b.epc && result.user == b.user)
    let ok = WriteReceipt.verified(epc: result.epc.hex, user: true)
    precondition(ok.success && ok.message.contains(result.epc.hex) && ok.message.contains("USER"))
    let fail = WriteReceipt.failure("0x10")
    precondition(!fail.success && fail.title != ok.title && fail.message == "0x10")
    print("Эмулятор: проверены выбор TID, объём USER, запись USER и EPC, контрольное чтение")
  }
}
