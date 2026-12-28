import Foundation

@main struct Tests {
  static func main() throws {
    precondition(frame(0x22, []).hex == "BB00220000227E")
    let sample = frame(0x22, [200, 48, 0] + Array(1...12) + [0, 0], 2)
    let id = try inventory(sample)
    precondition(id.hex == "0102030405060708090A0B0C")
    var bad = sample
    bad[8] ^= 1
    precondition((try? inventory(bad)) == nil)
    let pair = try splitFrames(
      sample + frame(34, [217, 52, 0] + Bytes(repeating: 1, count: 12) + [0, 0], 2))
    precondition(pair.count == 2 && (try? single(pair.map(inventory))) == nil)
    precondition((try? splitFrames(sample + bad)) == nil)
    let old = Bytes(repeating: 0, count: 12)
    precondition((try? plan(old, old)) == nil && (try? plan(old, [1, 2])) == nil)
    let p = try plan(old, id)
    precondition(
      p.mask == [1, 0, 0, 0, 32, 96, 0] + old && p.data == [0, 0, 0, 0, 1, 0, 2, 0, 6] + id)
    precondition((try? single([id, old, id])) == nil && (try? single([id])) == nil)
    precondition((try? single([id, id, id])) == id)
    print("Кадры, контрольная сумма, выбор и запись: успешно")
  }
}
