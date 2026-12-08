import CarPlay
import PlayarrUI
import UIKit

/// CarPlay's completion block for a tapped row, called once the row's work is done (CarPlay shows a spinner on the row
/// until then). CarPlay hands it over on the main thread and expects it back there.
struct CarDone: @unchecked Sendable {
  private let finish: () -> Void

  init(_ finish: @escaping () -> Void) {
    self.finish = finish
  }

  func callAsFunction() { finish() }
}

/// A picture still to load into a template on the car's screen, and where it goes once loaded.
struct CarPendingArt: Sendable {
  let art: CarArt
  let points: CGFloat
  let apply: @MainActor @Sendable (UIImage) -> Void
}

/// `CarCatalog`'s values as CarPlay's templates (plan 12): a list row for each row, a row of covers for each row of
/// covers, with the pictures loaded before or placeholders, and what's still to load.
@MainActor
struct CarTemplates {
  let artwork: CarArtwork
  /// Whether a row plays what's playing now (its now-playing bars).
  let isPlaying: (CarRow) -> Bool
  /// What a tapped row does; `CarDone` once it's done.
  let perform: @MainActor @Sendable (CarRow, CarDone) -> Void

  /// A tab's list, its title and symbol on the tab bar.
  func list(for tab: CarTab) -> (template: CPListTemplate, pending: [CarPendingArt]) {
    let built = sections(tab.sections)
    let template = CPListTemplate(title: tab.title, sections: built.sections)
    template.tabTitle = tab.title
    template.tabImage = UIImage(systemName: tab.symbol)
    return (template, built.pending)
  }

  /// A list a row opens (or Up Next's), with what it says when it's empty.
  func list(title: String, sections: [CarSection], empty: String) -> (template: CPListTemplate, pending: [CarPendingArt]) {
    let built = self.sections(sections)
    let template = CPListTemplate(title: title, sections: built.sections)
    template.emptyViewTitleVariants = [empty]
    return (template, built.pending)
  }

  func sections(_ sections: [CarSection]) -> (sections: [CPListSection], pending: [CarPendingArt]) {
    var pending: [CarPendingArt] = []
    let built = sections.map { section in
      switch section {
      case .rows(let header, let rows):
        CPListSection(items: rows.map { item($0, pending: &pending) }, header: header, sectionIndexTitle: nil)
      case .covers(let title, let rows):
        CPListSection(items: [covers(title, rows, pending: &pending)])
      }
    }
    return (built, pending)
  }

  /// A list row: its title, subtitle and picture; a disclosure for a list it opens; the now-playing bars when it plays
  /// what's playing. A row that only says something has no handler.
  private func item(_ row: CarRow, pending: inout [CarPendingArt]) -> CPListItem {
    let points = CPListItem.maximumImageSize.width
    let opens = if case .open = row.action { true } else { false }
    let item = CPListItem(
      text: row.title, detailText: row.subtitle, image: artwork.placeholder(row.art, points: points), accessoryImage: nil,
      accessoryType: opens ? .disclosureIndicator : .none)
    item.isPlaying = isPlaying(row)
    if row.action != nil {
      let perform = perform
      item.handler = Self.selecting { done in perform(row, done) }
    }
    if let art = row.art, artwork.needsLoading(art, points: points) {
      pending.append(CarPendingArt(art: art, points: points) { [weak item] image in item?.setImage(image) })
    }
    return item
  }

  /// A row of covers under `title`, each with its title and subtitle beneath; a tap plays the cover's row.
  private func covers(_ title: String, _ rows: [CarRow], pending: inout [CarPendingArt]) -> CPListImageRowItem {
    let points = CPListImageRowItemRowElement.maximumImageSize.width
    let elements = rows.map {
      CPListImageRowItemRowElement(image: artwork.placeholder($0.art, points: points) ?? UIImage(), title: $0.title, subtitle: $0.subtitle)
    }
    let item = CPListImageRowItem(text: title, elements: elements, allowsMultipleLines: false)
    let perform = perform
    item.listImageRowHandler = Self.selectingCover { index, done in
      guard rows.indices.contains(index) else { return done() }
      perform(rows[index], done)
    }
    for (row, element) in zip(rows, elements) {
      guard let art = row.art, artwork.needsLoading(art, points: points) else { continue }
      pending.append(
        CarPendingArt(art: art, points: points) { [weak item, weak element] image in
          guard let item, let element else { return }
          element.image = image
          // Handed back, so the row is drawn again with the picture.
          item.elements = item.elements
        })
    }
    return item
  }

  /// A row's handler. Not the main actor's: a closure made here would be, and trap if CarPlay ever called it off the
  /// main thread (conventions §5); it hops there explicitly.
  nonisolated static func selecting(
    _ perform: @escaping @MainActor @Sendable (CarDone) -> Void
  ) -> (any CPSelectableListItem, @escaping () -> Void) -> Void {
    { _, completion in
      let done = CarDone(completion)
      Task { @MainActor in perform(done) }
    }
  }

  /// A row of covers' handler, with the cover tapped; hops to the main actor as `selecting(_:)` does.
  nonisolated static func selectingCover(
    _ perform: @escaping @MainActor @Sendable (Int, CarDone) -> Void
  ) -> (CPListImageRowItem, Int, @escaping () -> Void) -> Void {
    { _, index, completion in
      let done = CarDone(completion)
      Task { @MainActor in perform(index, done) }
    }
  }
}
