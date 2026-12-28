enum WriteReceipt {
  case verified(epc: String, user: Bool)
  case failure(String)

  var success: Bool {
    if case .verified = self { return true }
    return false
  }
  var title: String {
    success
      ? tr("Запись успешна", "Write successful")
      : tr("Запись не подтверждена", "Write not verified")
  }
  var symbol: String { success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill" }
  var message: String {
    switch self {
    case .verified(let epc, let user):
      return tr(
        "Контрольное чтение подтвердило данные метки.\nEPC: ",
        "Readback verified the tag data.\nEPC: ") + epc
        + (user ? tr("\nПользовательская память USER совпадает.", "\nUSER memory matches.") : "")
    case .failure(let detail): return detail
    }
  }
}
