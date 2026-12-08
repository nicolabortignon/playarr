import CarPlay
import PlayarrAPI
import UIKit

/// The car's screen (plan 12): connects a `CarController` to the app's model. Connecting never starts music.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var controller: CarController?

  func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
    Log.player.info("car: connected")
    guard let model = AppModelHolder.model else {
      // `PlayarrApp.init` sets it before any scene connects; without it, the car says nobody's signed in.
      interfaceController.setRootTemplate(CarController.notSignedIn(), animated: false, completion: nil)
      return
    }
    controller = CarController(model: model, interface: interfaceController)
    controller?.start()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    Log.player.info("car: disconnected")
    controller?.stop()
    controller = nil
  }
}
