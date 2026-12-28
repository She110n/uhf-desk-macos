import Foundation

@main struct Checks {
  static func main() throws {
    let old = try JSONDecoder().decode(
      [Snapshot].self,
      from: Data(
        #"[{"name":"А","date":1,"epc":[1,2,3,4]},{"name":"Б","date":2,"epc":[1,2,3,4]}]"#.utf8))
    precondition(old.count == 2 && old[0].id != old[1].id && old[0].user == nil)
    for size in [0, 1, 16, 43, 64, 150] {
      let bank = try measure { a, n in a + n > size ? nil : Bytes(repeating: 1, count: n * 2) }
      precondition(bank.count == size * 2)
    }
    var s = old[0]
    s.tid = try parse("E2 80 38 21 20 00 68 23 00 2B 66 E5")
    s.user = [0, 65, 255]
    precondition(s.chip.contains("Higgs"))
    s.user = [1, 2, 3, 4]
    var dest = s
    dest.user = [0, 0, 0, 0, 9, 9]
    dest.epc = [0, 0]
    let jobs = try changes(s, dest, false, true)
    precondition(jobs.count == 1 && jobs.first?.bank == 3 && jobs.first?.bytes == [1, 2, 3, 4])
    precondition((try? changes(s, dest, true, true)) == nil)
    dest.epc = [1, 2, 5, 6]
    let tail = try changes(s, dest, true, false)
    precondition(tail.count == 1 && tail[0].offset == 3 && tail[0].bytes == [3, 4])
    s.user = [0, 65, 255]
    let text = escaped(s.user!)
    precondition((try? ascii(text)) == s.user && (try? parse("A")) == nil)
    let d = try JSONEncoder().encode(s)
    let copy = try JSONDecoder().decode(Snapshot.self, from: d)
    precondition(copy.id == s.id && copy.user == s.user)
    precondition(diff([1, 2], [1, 3, 4]) == [1, 2])
    print("Библиотека, дамп, сравнение и редактор: успешно")
  }
}
