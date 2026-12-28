import Foundation

@main struct Detect {
  static func main() throws {
    precondition(supportedBridge(0x10C4, 0xEA60) && supportedBridge(0x1A86, 0x7523))
    precondition(supportedBridge(0x067B, 0x2303) && supportedBridge(0x0403, 0x6015))
    precondition(!supportedBridge(0x05AC, 0x1234))
    precondition(isCompatibleReader("QM100 V1.0") && isCompatibleReader("JRD-4035 V2"))
    precondition(!isCompatibleReader("USB UART") && !isCompatibleReader("M1000"))
    let paths = ["A": ["fake", "alias"], "B": ["busy"], "C": ["unknown"]]
    let list = discover(paths) { p in
      p == "busy" ? nil : p == "unknown" ? "USB UART" : "M100 26dBm V1.0"
    }
    precondition(list.count == 1 && list.first?.path == "fake")
    precondition(discover([:]) { _ in nil }.isEmpty)
    print("Фильтрация, отключение и дубли: успешно")
    if CommandLine.arguments.contains("--hardware") {
      let g = candidates()
      print(g)
      let actual = discover(g) { try? Reader($0).info() }
      print(actual)
      guard actual.count == 1 else { exit(1) }
    }
  }
}
