import PlayarrAPI
import Testing
@testable import PlayarrUI

@Suite struct RequestGateTests {
  @Test func allowsRequestsOnlyWithManagerRequestsOnAndTheRight() {
    #expect(RequestGate(health: health(), account: account()).allowsRequests)
    #expect(!RequestGate(health: health(requests: false), account: account()).allowsRequests)
    #expect(!RequestGate(health: health(), account: account(canRequest: false)).allowsRequests)
    #expect(!RequestGate(health: health(), account: nil).allowsRequests)
  }

  @Test func showsDiscoverOnlyWithManager() {
    #expect(RequestGate(health: health(), account: account(canRequest: false)).hasManager)
    #expect(!RequestGate(health: health(manager: false, requests: false), account: account()).hasManager)
  }

  @Test func knowsWhoseRequestsWaitForApproval() {
    let asks = RequestGate(health: health(), account: account(requestAccess: .ask))
    #expect(asks.asksFirst)
    // It may still ask: the old apps' canRequest stays true.
    #expect(asks.allowsRequests)
    #expect(!RequestGate(health: health(), account: account(requestAccess: .on)).asksFirst)
    #expect(!RequestGate(health: health(), account: account(canRequest: false, requestAccess: .off)).asksFirst)
    // A server that predates it.
    #expect(!RequestGate(health: health(), account: account()).asksFirst)
  }

  @Test func hidesNothingTheAccountMayUseBeforeHealthIsKnown() {
    let gate = RequestGate(health: nil, account: account())
    #expect(gate.hasManager)
    #expect(gate.allowsRequests)
    #expect(!RequestGate(health: nil, account: account(canRequest: false)).allowsRequests)
  }

  @MainActor @Test func canSaveWithoutAManagerBeforeAndAfterHealthLoads() {
    let stored = account(requestAccess: .wishlist)
    #expect(RequestGate(health: nil, account: stored).wishlistOnly)
    var live = health(manager: false)
    live.wishlistOnly = true
    let gate = RequestGate(health: live, account: account(requestAccess: .ask))
    #expect(gate.wishlistOnly && !gate.asksFirst && gate.allowsRequests)
    #expect(NoRequests.of(gate, admin: false) == .wishlist)
    #expect(NoRequests.wishlist.action?.destination == .search)
    #expect(BeyondLibrary.explanation(gate) == "Save albums for later in your wishlist.")
    #expect(RequestsPage.description(admin: true, gate: gate).contains("won’t start a search"))
    #expect(!RequestGate(health: live, account: account(canRequest: false)).allowsRequests)
  }
}
