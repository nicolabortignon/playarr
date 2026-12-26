import PlayarrAPI

/// What Requests says with nothing on it (docs/design.md, "What isn't possible here"; pages/Requests.tsx NoRequests):
/// where asking is possible, how to ask; where it isn't, why and who can change it, never a button that leads nowhere.
/// An admin is offered the way to change it, a member told that an admin can.
enum NoRequests: Equatable, Sendable {
  case wishlist
  /// Manager, and requests on for this account: how to ask for an album.
  case ask
  /// The same, for an account whose requests wait for an admin's approval.
  case askFirst
  /// No Manager source.
  case needsManager(admin: Bool)
  /// This account may not request.
  case cantRequest(admin: Bool)
  /// Requests are turned off on the server.
  case turnedOff(admin: Bool)

  /// Where to go to change it.
  enum Destination: Equatable, Sendable {
    case search
    case settings(SettingsPanel)
  }

  struct Action: Equatable, Sendable {
    let title: String
    let systemImage: String
    let destination: Destination
  }

  /// From what the server says it allows (`gate`, once its health is known) and who's asking.
  static func of(_ gate: RequestGate, admin: Bool) -> NoRequests {
    if gate.wishlistOnly { return gate.allowsRequests ? .wishlist : .cantRequest(admin: admin) }
    if !gate.hasManager { return .needsManager(admin: admin) }
    if !gate.canRequest { return .cantRequest(admin: admin) }
    guard gate.allowsRequests else { return .turnedOff(admin: admin) }
    return gate.asksFirst ? .askFirst : .ask
  }

  var line: PageLines.Line {
    switch self {
    case .wishlist:
      PageLines.Line("Your wishlist is empty.", "Find an album in Search and tap Add to wishlist to save it for later.")
    case .ask:
      PageLines.Line("Your wishlist is empty.", "Find an album in Search and tap Add to wishlist. Your library manager searches for it automatically.")
    case .askFirst:
      PageLines.Line(
        "Your wishlist is empty.", "Find an album in Search and tap Add to wishlist. The library manager waits for admin approval before searching.")
    case .needsManager(true):
      PageLines.Line("Automatic searches need a library manager.", "Connect one in Sources or choose Save only in Accounts.")
    case .needsManager(false):
      PageLines.Line("Automatic searches aren’t set up.", "An admin can connect a library manager or let you save albums for later.")
    case .cantRequest(let admin):
      PageLines.Line("Your wishlist is off.", admin ? "Allow it for yourself in Settings → Accounts." : "An admin can allow it.")
    case .turnedOff(true):
      PageLines.Line("Automatic searches are off.", "Turn them on in Settings or choose Save only in Accounts.")
    case .turnedOff(false):
      PageLines.Line("Automatic searches are off on this server.", "An admin can turn them on.")
    }
  }

  var action: Action? {
    switch self {
    case .wishlist, .ask, .askFirst: Action(title: "Search", systemImage: "magnifyingglass", destination: .search)
    case .needsManager(true): Action(title: "Connect library manager", systemImage: "gearshape", destination: .settings(.sources))
    case .turnedOff(true): Action(title: "Turn them on", systemImage: "gearshape", destination: .settings(.requests))
    default: nil
    }
  }
}
