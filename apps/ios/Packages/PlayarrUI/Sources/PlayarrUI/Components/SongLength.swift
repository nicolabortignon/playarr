import PlayarrAPI
import PlayarrPlayer
import SwiftUI

/// A song's length in a list, after its tempo as Playarr measured it ("130.3  5:56"), as the web's song lists show
/// (apps/web/src/components/Tempo.tsx), in the meta role and `.muted` (`.paperDim` over art). The tempo shows at regular
/// width and standard text sizes. At accessibility sizes give the duration the whole line, as on a phone.
struct SongLength: View {
  let track: Track
  var font: Font = Font.mono(.caption).monospacedDigit()
  var overArt = false

  @Environment(AccountSession.self) private var session
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize

  nonisolated static func showsTempo(width: UserInterfaceSizeClass?, typeSize: DynamicTypeSize) -> Bool {
    width == .regular && !typeSize.isAccessibilitySize
  }

  var body: some View {
    let maps = session.player.transitions.mixMaps
    let showsTempo = Self.showsTempo(width: sizeClass, typeSize: typeSize)
    HStack(spacing: 10) {
      if showsTempo, let bpm = maps.map(track.recordingId)?.bpm, bpm > 0 {
        Text(bpm, format: .number.precision(.fractionLength(1)))
          .accessibilityLabel("\(Int(bpm.rounded())) BPM")
      }
      Text(Format.time(track.duration))
    }
    .font(font)
    .foregroundStyle(overArt ? AnyShapeStyle(.paperDim) : AnyShapeStyle(.muted))
    .task(id: showsTempo ? track.recordingId : nil) {
      if showsTempo { maps.want(track) }
    }
  }
}
