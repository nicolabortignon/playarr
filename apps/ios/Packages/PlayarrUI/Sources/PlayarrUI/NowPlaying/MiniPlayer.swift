import PlayarrAPI
import PlayarrPlayer
import SwiftUI

/// The mini player above the tabs (apps/web/src/components/PlayerBar.tsx `MiniPlayer`): tap to open Now Playing,
/// which grows out of its cover.
struct MiniPlayer: View {
  let session: AccountSession
  @Environment(Theme.self) private var theme
  @Environment(\.dynamicTypeSize) private var typeSize

  /// The cover's side: round, so the zoom into Now Playing starts from a circle.
  static let cover: CGFloat = 32

  /// VoiceOver keeps the full song and artist even as the next song takes over the second line.
  nonisolated static func spoken(title: String, artist: String, next: String?) -> String {
    [title, artist, next].compactMap { $0 }.joined(separator: ", ")
  }

  var body: some View {
    let player = session.player
    if let track = player.queue.currentTrack {
      HStack(spacing: 12) {
        Button { session.router.nowPlaying = true } label: {
          HStack(spacing: 12) {
            // The cover, round, ringed by how far into the song it is (filling clockwise from the top), rather than a bar
            // along the glass's edge: the accessory's own inset kept a bar off its bottom. During a DJ blend, both songs'.
            PlayerCover(player: player, track: track, points: Self.cover, circle: true)
              .nowPlayingZoomSource(corner: Self.cover / 2)
              .padding(4)
              .overlay {
                ProgressRing(fraction: player.duration > 0 ? min(1, player.time / player.duration) : 0, lineWidth: 2)
                  .glidingTint(theme.accent)
                  .accessibilityHidden(true)
              }
            // The tab accessory stays one control tall. At accessibility sizes give its height to the title.
            if typeSize.isAccessibilitySize {
              Text(track.title).font(.sans(.caption2)).lineLimit(1).minimumScaleFactor(0.75)
            } else {
              VStack(alignment: .leading, spacing: 0) {
                Text(track.title).font(.sans(.subheadline)).lineLimit(1)
                PlayerSecondLine(player: player, usual: Text(track.artistName))
                  .font(.sans(.caption)).foregroundStyle(.paperDim).lineLimit(1)
              }
            }
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open now playing")
        .accessibilityValue(Self.spoken(title: track.title, artist: track.artistName, next: player.endOfSongLine))
        .accessibilityShowsLargeContentViewer { Text("\(track.title), \(track.artistName)") }
        PlayPauseButton(player: player, size: 44, filled: false)
        Button { player.next() } label: { Image(systemName: "forward.fill").font(.icon(.toolbar)).frame(width: 44, height: 44).contentShape(Rectangle()) }
          .buttonStyle(.plain)
          .accessibilityLabel("Next")
      }
      .padding(.leading, 6)
      .padding(.trailing, 12)
      .accessibilityIdentifier("miniPlayer")
    }
  }
}
