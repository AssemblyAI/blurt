import Testing

@Suite("WaitBudget")
struct WaitBudgetTests {
  @Test("a stalled runner costs one capped tick, not the whole wait")
  func stallIsCapped() {
    var budget = WaitBudget(.seconds(30))
    budget.charge(.seconds(31))
    #expect(!budget.isSpent)
  }

  @Test("a hang still runs out after its full time of ordinary ticks")
  func hangRunsOut() {
    var budget = WaitBudget(WaitBudget.poll * 3)
    budget.charge(WaitBudget.poll)
    budget.charge(WaitBudget.poll)
    #expect(!budget.isSpent)
    budget.charge(WaitBudget.poll)
    #expect(budget.isSpent)
  }
}
