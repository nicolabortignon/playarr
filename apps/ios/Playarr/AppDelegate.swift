import Intents
import PlayarrPlayer
import PlayarrUI
import UIKit

/// The app's side of downloads on the background session: the session is made at launch, so a relaunch for finished
/// downloads reconnects to it, and the system's completion handler is called once it has handed over every event. At
/// launch it also asks MetricKit for the app's hang and crash reports (`HangReports`, for Copy diagnostics). Siri's media
/// requests are handled here, in the app's process, where the player and the session live (plan 12).
final class AppDelegate: NSObject, UIApplicationDelegate {
  private var finishBackgroundEvents: (() -> Void)?

  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    _ = URLSessionTransport.background
    HangReports.shared.start()
    return true
  }

  /// Every screen turns; an iPhone not upside down (`OrientationPolicy`).
  func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
    OrientationPolicy.mask
  }

  /// "Play … on Playarr", "I like this song", "Add this to <playlist>".
  func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
    switch intent {
    case is INPlayMediaIntent: PlayMediaHandler()
    case is INUpdateMediaAffinityIntent: MediaAffinityHandler()
    case is INAddMediaIntent: AddMediaHandler()
    default: nil
    }
  }

  func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    guard identifier == URLSessionTransport.backgroundIdentifier else { return completionHandler() }
    finishBackgroundEvents = completionHandler
    URLSessionTransport.background.whenEventsFinish { [weak self] in
      Task { @MainActor [weak self] in
        self?.finishBackgroundEvents?()
        self?.finishBackgroundEvents = nil
      }
    }
  }
}
