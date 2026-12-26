import Foundation
import Testing
@testable import PlayarrPlayer

@Suite(.serialized)
struct DownloadTests {
  let body = Data((0..<200_000).map { UInt8($0 % 251) })

  func download(_ path: String, firstByte: Int64 = 0, file: URL? = nil, finalFile: URL? = nil) -> Download {
    Download(
      request: StubServer.request(path), firstByte: firstByte, file: file ?? temporaryDirectory().appending(path: "f.part"),
      finalFile: finalFile, retryDelay: .milliseconds(5), configuration: StubServer.configuration)
  }

  @Test func readersGetBytesAsTheyArrive() async throws {
    StubServer.serve("/stream/1", .init(body: body))
    let d = download("/stream/1")
    d.start()
    let first = try await d.bytes(at: 0, maxLength: 1000)
    #expect(first == body.prefix(first.count))
    #expect(!first.isEmpty)
    let later = try await d.bytes(at: 150_000, maxLength: 10)
    #expect(later == body.subdata(in: 150_000..<150_000 + later.count))
    try await d.waitUntilFinished()
    #expect(try await d.bytes(at: Int64(body.count), maxLength: 10).isEmpty)
    #expect(try Data(contentsOf: d.file) == body)
  }

  /// Readers seek independently while the last chunk moves the partial file into the cache. Original files
  /// move on HTTP completion, encoded files when the padding starts.
  @Test(arguments: [false, true])
  func concurrentReadersFollowTheFileAcrossCompletion(encoded: Bool) async throws {
    let stream = encoded ? try Data(contentsOf: StreamPaddingTests.fixture) : body
    let expected = encoded ? stream.prefix(Int(StreamPaddingTests.audioBytes)) : stream
    let path = encoded ? "/stream/concurrent/aac" : "/stream/concurrent"
    StubServer.serve(path, .init(body: stream, chunk: 4096, pause: .microseconds(100)))
    let final = temporaryDirectory().appending(path: encoded ? "song.m4a" : "song.mp3")
    let part = final.appendingPathExtension("part")
    let d = Download(
      request: StubServer.request(path), file: part, finalFile: final, endsAtPadding: encoded,
      configuration: StubServer.configuration)

    try await withThrowingTaskGroup(of: Void.self) { group in
      for reader in 0..<12 {
        group.addTask {
          let start = reader * 137
          var received = Data()
          while true {
            let chunk = try await d.bytes(at: Int64(start + received.count), maxLength: 1024 + reader)
            if chunk.isEmpty { break }
            received.append(chunk)
          }
          #expect(received == expected.dropFirst(start))
        }
      }
      d.start()
      try await group.waitForAll()
    }
    #expect(d.file == final)
    #expect(!FileManager.default.fileExists(atPath: part.path))
    #expect(try Data(contentsOf: final) == expected)
  }

  /// An encoded stream's download ends where its padding starts (plan 2 §1): the bytes before it are the whole file.
  @Test func anEncodedStreamEndsAtItsPadding() async throws {
    let stream = try Data(contentsOf: StreamPaddingTests.fixture)
    StubServer.serve("/stream/20/aac", .init(body: stream, chunk: 4096))
    let folder = temporaryDirectory()
    let d = Download(
      request: StubServer.request("/stream/20/aac"), file: folder.appending(path: "20.normal.m4a.part"),
      finalFile: folder.appending(path: "20.normal.m4a"), retryDelay: .milliseconds(5), endsAtPadding: true,
      configuration: StubServer.configuration)
    let finished = Flag()
    d.onFinish { finished.set() }
    d.start()
    try await d.waitUntilFinished()
    #expect(d.isFinished && finished.isSet)
    #expect(d.received == StreamPaddingTests.audioBytes)
    #expect(d.file.lastPathComponent == "20.normal.m4a")
    #expect(try Data(contentsOf: d.file) == stream.prefix(Int(StreamPaddingTests.audioBytes)))
    #expect(try await d.bytes(at: StreamPaddingTests.audioBytes, maxLength: 10).isEmpty)
  }

  @Test func anEncodedStreamCutOffIsTakenUpFromWhereItStoppedAndStillEndsAtItsPadding() async throws {
    let stream = try Data(contentsOf: StreamPaddingTests.fixture)
    StubServer.serve("/stream/21/aac", .init(body: stream, chunk: 1000, breakAfter: 12_000, breaks: 1))
    let folder = temporaryDirectory()
    let part = folder.appending(path: "21.normal.m4a.part")
    // An earlier run's first 5000 bytes, then this one's: the walk to the padding goes through both.
    try stream.prefix(5000).write(to: part)
    let d = Download(
      request: StubServer.request("/stream/21/aac"), file: part, finalFile: folder.appending(path: "21.normal.m4a"),
      retryDelay: .milliseconds(5), endsAtPadding: true, configuration: StubServer.configuration)
    d.start()
    try await d.waitUntilFinished()
    #expect(try Data(contentsOf: d.file) == stream.prefix(Int(StreamPaddingTests.audioBytes)))
    #expect(StubServer.requests("/stream/21/aac").first == "bytes=5000-")
  }

  @Test func aBrokenConnectionIsAskedAgainFromWhereItStoppedThreeTimes() async throws {
    StubServer.serve("/stream/2", .init(body: body, breakAfter: 50_000, breaks: 3))
    let d = download("/stream/2")
    d.start()
    try await d.waitUntilFinished()
    #expect(try Data(contentsOf: d.file) == body)
    // Each time from the byte it had (bytes in flight when a connection breaks may be lost, so not always 50 000).
    let ranges = StubServer.requests("/stream/2")
    #expect(ranges.count == 4)
    #expect(ranges.first == .some(nil))
    let starts = ranges.dropFirst().compactMap { $0.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } }
    #expect(starts.count == 3 && starts == starts.sorted() && starts.allSatisfy { $0 > 0 })
  }

  @Test func aFourthBreakInARowWithNothingArrivingIsAFailure() async throws {
    StubServer.serve("/stream/3", .init(body: body, breakAfter: 0, breaks: 4))
    let d = download("/stream/3")
    d.start()
    await #expect(throws: Download.Failure.network) { try await d.waitUntilFinished() }
  }

  /// A flaky connection that keeps giving some bytes before it breaks never runs out of tries: each break counts from
  /// the bytes that came before it.
  @Test func breaksBetweenBytesArrivingNeverRunOutOfTries() async throws {
    StubServer.serve("/download-tests/retry-after-progress", .init(body: body, breakAfter: 10_000, breaks: 6))
    let d = download("/download-tests/retry-after-progress")
    d.start()
    try await d.waitUntilFinished()
    #expect(try Data(contentsOf: d.file) == body)
    #expect(StubServer.requests("/download-tests/retry-after-progress").count == 7)
  }

  /// How fast the bytes come in goes to the meter, from the first bytes (the wait for them is the server's).
  @Test func measuresHowFastTheBytesComeIn() async throws {
    // 200 000 bytes in chunks of 8 KB, 20 ms apart: about 400 KB/s, 3 Mbps.
    StubServer.serve("/stream/8", .init(body: body, chunk: 8 * 1024, pause: .milliseconds(20)))
    let meter = Bandwidth()
    let d = Download(
      request: StubServer.request("/stream/8"), file: temporaryDirectory().appending(path: "f.part"), retryDelay: .milliseconds(5),
      meter: meter, configuration: StubServer.configuration)
    d.start()
    try await d.waitUntilFinished()
    let kbps = try #require(meter.estimate())
    #expect(kbps > 1000 && kbps < 4000, "measured \(kbps) kbps")
  }

  @Test func theServersRefusalCarriesItsMessage() async throws {
    StubServer.serve("/stream/4", .init(body: Data(#"{"error":"Cannot read audio file: gone"}"#.utf8), status: 502))
    let d = download("/stream/4")
    d.start()
    await #expect(throws: Download.Failure.server(status: 502, message: "Cannot read audio file: gone")) {
      try await d.bytes(at: 0, maxLength: 10)
    }
  }

  @Test func startsFromAByteAndContinuesAnEarlierFile() async throws {
    StubServer.serve("/stream/5", .init(body: body))
    let dir = temporaryDirectory()
    let part = dir.appending(path: "5.flac.part")
    try body.prefix(70_000).write(to: part)
    let d = download("/stream/5", file: part, finalFile: dir.appending(path: "5.flac"))
    d.start()
    try await d.waitUntilFinished()
    #expect(StubServer.requests("/stream/5") == ["bytes=70000-"])
    #expect(d.file == dir.appending(path: "5.flac"))
    #expect(try Data(contentsOf: d.file) == body)

    StubServer.serve("/levelled", .init(body: body))
    let fromByte = download("/levelled", firstByte: 1000)
    fromByte.start()
    try await fromByte.waitUntilFinished()
    #expect(try Data(contentsOf: fromByte.file) == body.dropFirst(1000))
  }

  @Test func aServerIgnoringTheRangeStillGivesTheRightBytes() async throws {
    StubServer.serve("/stream/6", .init(body: body, ignoresRange: true))
    let d = download("/stream/6", firstByte: 5000)
    d.start()
    try await d.waitUntilFinished()
    #expect(try Data(contentsOf: d.file) == body.dropFirst(5000))
  }

  @Test func aCancelledReaderStopsWaiting() async throws {
    StubServer.serve("/stream/7", .init(body: body, pause: .seconds(10)))
    let d = download("/stream/7")
    d.start()
    let reader = Task { try await d.bytes(at: 190_000, maxLength: 10) }
    try await Task.sleep(for: .milliseconds(20))
    reader.cancel()
    await #expect(throws: CancellationError.self) { try await reader.value }
    d.cancel()
  }
}
