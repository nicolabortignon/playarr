import Foundation
import Testing
@testable import PlayarrPlayer

/// Two fragments with 43 and 89 AAC packets, followed by a padding box.
struct AACFragmentsTests {
  @Test func readsOnlyAudioAcrossFragmentAndPacketBoundaries() throws {
    let file = try Data(contentsOf: StreamPaddingTests.fixture)
    let start = try #require(AACFragments.mediaStart(in: file))
    #expect(start == 877)
    let expected = file[1149..<12198] + file[12654..<41600]
    for step in [1, 997, 4096, file.count] {
      let parser = AACFragments()
      var audio = Data()
      var count = 0
      for at in stride(from: start, to: file.count, by: step) {
        try parser.feed(file[at..<min(at + step, file.count)]) { packet in
          count += 1
          audio.append(packet)
        }
      }
      try parser.finish()
      #expect(count == 132)
      #expect(audio == expected)
    }
  }

  @Test func rejectsOtherFilesAndMalformedOrTruncatedFragments() throws {
    let file = try Data(contentsOf: StreamPaddingTests.fixture)
    #expect(AACFragments.mediaStart(in: file.prefix(32)) == nil)
    #expect(AACFragments.mediaStart(in: file.dropFirst()) == nil)
    let start = try #require(AACFragments.mediaStart(in: file))
    var other = file
    other[start + 4] = 0
    #expect(AACFragments.mediaStart(in: other) == nil)
    // A bad fragment size, track number, timestamp, packet count, offset, packet size or mdat length.
    for index in [0, 44, 68, 84, 88, 92, 264] {
      var bytes = file
      bytes[start + index] = 255
      let reader = AACFragments()
      #expect(throws: StreamDecoder.Failure.self) { try reader.feed(bytes.dropFirst(start)) { _ in } }
    }
    for end in [start + 7, start + 99, 12197] {
      let reader = AACFragments()
      try reader.feed(file[start..<end]) { _ in }
      #expect(throws: StreamDecoder.Failure.self) { try reader.finish() }
    }
  }

  @Test func tinyChunksStartPlayingBeforeTheNextFragment() throws {
    let file = try Data(contentsOf: StreamPaddingTests.fixture)
    for step in [1, 877, 1141, 12198] {
      let decoder = try StreamDecoder(fileType: try #require(StreamDecoder.fileType(forContainer: "m4a")))
      var heard = 0
      for at in stride(from: 0, to: 12198, by: step) {
        try decoder.feed(file[at..<min(12198, at + step)])
        while let block = try decoder.decode(maxFrames: 4096), block.frames > 0 { heard += block.frames }
      }
      #expect(heard > 20_000)
      try decoder.feed(file[12198..<41600])
      try decoder.endOfInput()
      while let block = try decoder.decode(maxFrames: 4096) { heard += block.frames }
      #expect(heard == 132_300)
    }
  }
}
