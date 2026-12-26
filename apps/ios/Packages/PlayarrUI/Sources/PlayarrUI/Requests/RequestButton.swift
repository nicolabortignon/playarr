import PlayarrAPI
import SwiftUI

/// One control for every state of an album that may not be in the library yet (components/Discover.tsx): Request →
/// Adding… (Looking up…) → Pending (the account asks an admin first, and they haven't answered) → Searching → 42% →
/// Importing → In library; Try again when Manager has found nothing or failed; "3/12" and Request for an album partly
/// here. What can be tapped is a pill button, what only says how it's going a `StatusBadge`. Hidden where nothing may be
/// asked for.
public struct RequestButton: View {
  /// Where it sits.
  public enum Placement: Equatable, Sendable {
    /// In a card or a row: small, with Request filled with the accent.
    case inline
    /// An album page's own action, in its action row: large and outlined beside Play, or an icon once the row has no
    /// room for words (`compact`).
    case actionRow(compact: Bool)
  }

  let album: AlbumRef
  let availability: Availability
  var placement: Placement

  @Environment(DiscoverContext.self) private var context: DiscoverContext?

  public init(album: AlbumRef, availability: Availability, placement: Placement = .inline) {
    self.album = album
    self.availability = availability
    self.placement = placement
  }

  /// Request's glyph (docs/design.md, Icons), as Requests' own in the sidebar and Library.
  static let requestImage = "binoculars"

  public var body: some View {
    if let context {
      control(
        context.requests.buttonState(
          for: album, availability: availability, allowed: context.gate.allowsRequests, wishlistOnly: context.gate.wishlistOnly),
        context.requests)
    }
  }

  @ViewBuilder
  private func control(_ state: RequestButtonState, _ requests: RequestsModel) -> some View {
    switch state {
    case .hidden:
      EmptyView()
    case .saved:
      status(state, spokenAs: "Saved to wishlist", systemImage: "checkmark")
    case .requesting:
      // Pending: the verb with an ellipsis and a spinner. In a card nothing can be pressed meanwhile, so it's a
      // status (the web's too); in the action row the button stays, disabled, so the row doesn't change shape.
      if placement == .inline {
        StatusBadge(text: state.label, spinning: true, tone: .quiet).help(state.help ?? "")
      } else {
        ask(state, variant: .secondary, systemImage: nil, requests).disabled(true)
      }
    case .awaitingApproval:
      // Waiting for an admin's answer: an hourglass, quiet, as nothing is happening to it yet.
      if case .actionRow(compact: true) = placement {
        OutlinedIcon(progress: nil) { Image(systemName: "hourglass").foregroundStyle(.paperDim) }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Pending")
          .help(state.help ?? "")
      } else {
        StatusBadge(text: state.label, systemImage: "hourglass", tone: .quiet).help(state.help ?? "")
      }
    case .partial(let count, let summary, let albumId, let canRequest):
      partial(count: count, summary: summary, albumId: albumId, canRequest: canRequest, requests)
    case .request:
      // Binoculars, as the web's: Manager goes looking for it, apart from Download's arrow beside it on an album page.
      ask(state, variant: .primary, systemImage: Self.requestImage, requests)
    case .searchAgain:
      ask(state, variant: .secondary, systemImage: "clock", requests)
    case .retry:
      ask(state, variant: .secondary, systemImage: "exclamationmark.triangle", warning: true, requests)
    case .searching, .importing:
      status(state, spokenAs: state.label, spinning: true)
    case .downloading(let percent, _):
      status(state, spokenAs: "Downloading, \(percent)%", systemImage: "arrow.down", progress: Double(percent) / 100)
    case .inLibrary(let albumId):
      inLibrary(state, albumId: albumId)
    }
  }

  /// A button that asks Manager for the album. In a card Request is the main action (`variant`); in the action row
  /// Play is, so it's outlined there, and asks for the rest of the album.
  @ViewBuilder
  private func ask(
    _ state: RequestButtonState, variant: PillVariant, systemImage: String?, warning: Bool = false, _ requests: RequestsModel
  ) -> some View {
    let wishlistOnly = context?.gate.wishlistOnly == true
    let button = Button { requests.request(album, wishlistOnly: wishlistOnly) } label: {
      switch placement {
      case .inline where state == .request:
        ViewThatFits(in: .horizontal) {
          title(state.label, systemImage: systemImage, warning: warning)
          Text(state.label)
          Image(systemName: Self.requestImage)
        }
        .accessibilityLabel(state.label)
      case .inline, .actionRow(compact: false): title(state.label, systemImage: systemImage, warning: warning)
      case .actionRow(compact: true): icon(systemImage, warning: warning)
      }
    }
    switch placement {
    case .inline:
      button.buttonStyle(.pill(variant, size: .small)).help(state.help ?? "")
    case .actionRow(compact: false):
      button.buttonStyle(.pill(.secondary, size: .large)).help(state.help ?? "")
    case .actionRow(compact: true):
      button.buttonStyle(.outlinedIcon).accessibilityLabel(state.label).help(state.help ?? "")
    }
  }

  /// "3/12" opening the album, and Request for the rest.
  @ViewBuilder
  private func partial(count: String, summary: String, albumId: Int?, canRequest: Bool, _ requests: RequestsModel) -> some View {
    switch placement {
    case .inline:
      // Request loses its icon where the two don't fit a card.
      ViewThatFits(in: .horizontal) {
        partialPair(count: count, summary: summary, albumId: albumId, canRequest: canRequest, withIcon: true, requests)
        partialPair(count: count, summary: summary, albumId: albumId, canRequest: canRequest, withIcon: false, requests)
      }
    case .actionRow:
      // On the album's own page: only the request for the rest.
      if canRequest { ask(.request, variant: .secondary, systemImage: Self.requestImage, requests) }
    }
  }

  private func partialPair(
    count: String, summary: String, albumId: Int?, canRequest: Bool, withIcon: Bool, _ requests: RequestsModel
  ) -> some View {
    HStack(spacing: 6) {
      if let albumId {
        NavigationLink(value: DiscoverDestination.libraryAlbum(id: albumId).route) { Text(count).monospacedDigit() }
          .buttonStyle(.pill(.secondary, size: .small))
          .accessibilityLabel("\(summary): open the album")
          .help(summary)
      } else {
        StatusBadge(text: count, tone: .quiet).accessibilityLabel(summary).help(summary)
      }
      if canRequest {
        let wishlistOnly = context?.gate.wishlistOnly == true
        Button { requests.request(album, wishlistOnly: wishlistOnly) } label: {
          if withIcon { Label("Add to wishlist", systemImage: Self.requestImage) } else { Image(systemName: Self.requestImage) }
        }
        .buttonStyle(.pill(.primary, size: .small))
        .accessibilityLabel("Add to wishlist")
        .help("Add to wishlist")
      }
    }
  }

  /// How it's going: a badge, or in a crowded action row a circle with a spinner or a filling ring.
  @ViewBuilder
  private func status(
    _ state: RequestButtonState, spokenAs label: String, systemImage: String? = nil, spinning: Bool = false, progress: Double? = nil
  ) -> some View {
    if case .actionRow(compact: true) = placement {
      OutlinedIcon(progress: progress) {
        if spinning {
          ProgressView()
        } else if let systemImage {
          Image(systemName: systemImage).foregroundStyle(.tint)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .help(state.help ?? "")
    } else {
      StatusBadge(text: state.label, systemImage: systemImage, spinning: spinning, progress: progress)
        .accessibilityLabel(label)
        .help(state.help ?? "")
    }
  }

  /// "In library" with a green tick, opening the album when there's one to open.
  @ViewBuilder
  private func inLibrary(_ state: RequestButtonState, albumId: Int?) -> some View {
    if let albumId {
      NavigationLink(value: DiscoverDestination.libraryAlbum(id: albumId).route) {
        Label {
          Text(state.label)
        } icon: {
          Image(systemName: "checkmark").foregroundStyle(.success)
        }
      }
      .buttonStyle(.pill(.secondary, size: placement == .inline ? .small : .large))
    } else {
      StatusBadge(text: state.label, systemImage: "checkmark", tone: .success)
    }
  }

  /// The words after the icon (a spinner while it asks); a warning's icon in red.
  private func title(_ text: String, systemImage: String?, warning: Bool) -> some View {
    Label {
      Text(text)
    } icon: {
      icon(systemImage, warning: warning)
    }
  }

  /// The icon alone, or a spinner while it asks. In the color of the words beside it (black on Request's accent),
  /// but for a warning's red: `.foreground` would be the screen's white, not the pill's.
  @ViewBuilder
  private func icon(_ systemImage: String?, warning: Bool) -> some View {
    if let systemImage, warning {
      Image(systemName: systemImage).foregroundStyle(.danger)
    } else if let systemImage {
      Image(systemName: systemImage)
    } else {
      ProgressView()
    }
  }
}
