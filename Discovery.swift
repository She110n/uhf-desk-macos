import Foundation
import IOKit

struct Module: Identifiable, Equatable {
  var id: String
  var path: String
  var model: String
}
// USB bridge IDs only define what to probe. A valid module response is still required.
func supportedBridge(_ vendor: Int, _ product: Int) -> Bool {
  switch (vendor, product) {
  case (0x0403, 0x6001), (0x0403, 0x6015),
    (0x10C4, 0xEA60), (0x10C4, 0xEA70),
    (0x1A86, 0x7523), (0x1A86, 0x5523), (0x1A86, 0x55D4),
    (0x067B, 0x2303):
    return true
  default: return false
  }
}
func isCompatibleReader(_ name: String) -> Bool {
  let first = name.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: {
    $0.isWhitespace
  }).first
  guard let first else { return false }
  return ["M100", "QM100", "YRM1001", "JRD-4035", "JRD-100"].contains(first.uppercased())
}
func candidates() -> [String: [String]] {
  var it: io_iterator_t = 0
  var result = [String: [String]]()
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOSerialBSDClient"), &it)
      == 0
  else { return [:] }
  defer { IOObjectRelease(it) }
  while case let o = IOIteratorNext(it), o != 0 {
    defer { IOObjectRelease(o) }
    func prop(_ key: String) -> Any? {
      IORegistryEntrySearchCFProperty(o, kIOServicePlane, key as CFString, kCFAllocatorDefault, 3)
    }
    guard let vid = prop("idVendor") as? Int, let pid = prop("idProduct") as? Int,
      supportedBridge(vid, pid),
      let p = prop("IOCalloutDevice") as? String, let loc = prop("locationID") as? Int
    else { continue }
    let serial = prop("USB Serial Number") as? String ?? String(format: "%04X:%04X", vid, pid)
    result[serial + " · " + String(loc, radix: 16), default: []].append(p)
  }
  return result.mapValues { $0.sorted { $0.count > $1.count } }
}
func discover(_ groups: [String: [String]], _ probe: (String) -> String?) -> [Module] {
  groups.keys.sorted().compactMap { id in
    for p in groups[id] ?? [] {
      if let name = probe(p), isCompatibleReader(name) {
        return Module(id: id, path: p, model: name)
      }
    }
    return nil
  }
}
