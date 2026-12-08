import PlayarrUI

/// The app's one `AppModel`, for what the system starts outside SwiftUI: Siri's handlers (`AppDelegate`) and the
/// CarPlay scene. Set once in `PlayarrApp.init`.
@MainActor
enum AppModelHolder {
  static var model: AppModel?
}
