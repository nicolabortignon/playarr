import PlayarrAPI

/// How the server handles additions to this account's wishlist.
public struct RequestGate: Equatable, Sendable {
  /// A library manager is set up for automated searches.
  public var hasManager: Bool
  /// Save-only accounts keep a personal list even on servers without a library manager.
  public var wishlistOnly: Bool
  /// The server reports whether additions are enabled for this account.
  public var allowsRequests: Bool
  /// The account may request and withdraw requests (DELETE /api/requests needs only this).
  public var canRequest: Bool
  /// An administrator must approve each new search.
  public var asksFirst: Bool

  public init(health: HealthStatus?, account: Account?) {
    canRequest = account?.canRequest ?? false
    wishlistOnly = health?.wishlistOnly ?? (account?.requestAccess == .wishlist)
    asksFirst = canRequest && !wishlistOnly && account?.requestAccess == .ask
    hasManager = !wishlistOnly && (health.map { $0.manager != nil } ?? true)
    allowsRequests = canRequest && (health?.requests ?? true)
  }
}
