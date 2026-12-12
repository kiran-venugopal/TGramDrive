import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts {
      IncomingRouterBridge.shared.handleIncomingURL(context.url)
    }
    for activity in connectionOptions.userActivities {
      _ = IncomingRouterBridge.shared.handleUserActivity(activity)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    for context in URLContexts {
      IncomingRouterBridge.shared.handleIncomingURL(context.url)
    }
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    super.scene(scene, continue: userActivity)
    _ = IncomingRouterBridge.shared.handleUserActivity(userActivity)
  }
}
