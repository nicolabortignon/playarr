import AudioToolbox
import Foundation

/// Core Audio on iOS and macOS 26 reads Playarr's AAC format and gapless packet table, then rejects its first
/// fragmented MP4 media box. This reader handles only the single-track layout written by apps/server/src/media/mp4.ts.
/// The converter still decodes the original packets using Core Audio's cookie and timing.
final class AACFragments {
  private var pending = Data()
  private var sizes: [Int] = []
  private var index = 0
  private var samples = 0
  private var ended = false

  /// Playarr writes a 32-byte M4A brand box, a movie header and the first fragment.
  static func mediaStart(in data: Data) -> Int? {
    guard data.count >= 40, word(data, 0) == 32,
      data.dropFirst(4).starts(with: "ftypM4A \0\0\0\0M4A mp42isomiso6".utf8),
      data.dropFirst(36).starts(with: "moov".utf8)
    else { return nil }
    let start = 32 + word(data, 32)
    guard start >= 40, data.count >= start + 8, data.dropFirst(start + 4).starts(with: "moof".utf8) else { return nil }
    return start
  }

  private static func word(_ bytes: Data, _ offset: Int) -> Int {
    bytes.dropFirst(offset).prefix(4).reduce(0) { ($0 << 8) | Int($1) }
  }

  /// Reads a fragment header followed by complete packets, keeping only a partial header or packet between reads.
  func feed(_ bytes: Data, packet: (Data) -> Void) throws {
    guard !ended else { return }
    if pending.isEmpty { pending = bytes } else { pending.append(bytes) }
    // Data slices can retain the whole input. Keep at most the incomplete header or packet.
    defer {
      if pending.startIndex > 0 { pending = pending.subdata(in: pending.indices) }
    }
    while true {
      if index < sizes.count {
        let size = sizes[index]
        guard pending.count >= size else { return }
        packet(Data(pending.prefix(size)))
        pending.removeFirst(size)
        index += 1
        samples += 1024
        continue
      }
      guard pending.count >= 8 else { return }
      if pending.dropFirst(4).starts(with: "free".utf8) {
        ended = true
        pending = Data()
        return
      }
      // moof contains mfhd and traf (tfhd, tfdt and trun). The server writes 92 fixed bytes, then
      // one 32-bit size per AAC packet (at most 431 per fragment). Each packet came from a 13-bit ADTS length.
      let length = Self.word(pending, 0)
      guard pending.dropFirst(4).starts(with: "moof".utf8), (96...(92 + 431 * 4)).contains(length) else { throw invalid }
      guard pending.count >= length + 8 else { return }
      let count = Self.word(pending, 84)
      guard length == 92 + count * 4,
        pending.dropFirst(36).starts(with: "tfhd".utf8), Self.word(pending, 40) == 0x020008,
        Self.word(pending, 44) == 1, Self.word(pending, 48) == 1024,
        pending.dropFirst(56).starts(with: "tfdt".utf8), Self.word(pending, 60) == 0x01000000,
        Self.word(pending, 64) == 0, Self.word(pending, 68) == samples,
        pending.dropFirst(76).starts(with: "trun".utf8), Self.word(pending, 80) == 0x0201,
        Self.word(pending, 88) == length + 8, pending.dropFirst(length + 4).starts(with: "mdat".utf8)
      else { throw invalid }
      sizes = (0..<count).map { Self.word(pending, 92 + 4 * $0) }
      guard sizes.allSatisfy({ (1...8191).contains($0) }), sizes.reduce(8, +) == Self.word(pending, length) else { throw invalid }
      pending.removeFirst(length + 8)
      index = 0
    }
  }

  func finish() throws {
    guard pending.isEmpty, index == sizes.count else { throw invalid }
  }

  private var invalid: StreamDecoder.Failure { .damaged(kAudioFileStreamError_UnspecifiedError) }
}
