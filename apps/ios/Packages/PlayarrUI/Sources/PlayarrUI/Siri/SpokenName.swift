import Foundation

/// A name as Siri hears it and the library writes it, compared loosely: case, accents, punctuation and a leading "the"
/// don't count ("The Beatles" is "beatles", "Sigur Rós" is "sigur ros", "AC/DC" is "ac dc").
struct SpokenName: Hashable, Sendable {
  let words: String

  init(_ text: String) {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    let spaced = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    var parts = String(spaced).split(separator: " ").map(String.init)
    if parts.count > 1, parts.first == "the" { parts.removeFirst() }
    words = parts.joined(separator: " ")
  }

  /// The same name. A name of punctuation alone ("?!", "…") names nothing, so it matches nothing.
  func matches(_ other: SpokenName) -> Bool { !words.isEmpty && words == other.words }

  /// Whether `other`'s words come in this name, whole and in order ("wind down tonight" contains "wind down").
  func contains(_ other: SpokenName) -> Bool { !other.words.isEmpty && " \(words) ".contains(" \(other.words) ") }
}
