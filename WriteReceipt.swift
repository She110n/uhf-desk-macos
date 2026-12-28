enum WriteReceipt {
  case verified(epc: String, user: Bool)
  case failure(String)

  var success: Bool {
    if case .verified = self { return true }
    return false
  }
  var title: String { success ? "Запись успешна" : "Запись не подтверждена" }
  var symbol: String { success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill" }
  var message: String {
    switch self {
    case .verified(let epc, let user):
      return "Контрольное чтение подтвердило данные метки.\nEPC: " + epc
        + (user ? "\nПользовательская память USER совпадает." : "")
    case .failure(let detail): return detail
    }
  }
}
