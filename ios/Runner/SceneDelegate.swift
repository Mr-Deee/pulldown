import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // pulldown://add?url=… from the share extension, when the app is launched by it.
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts { _ = PulldownCore.shared.open(context.url) }
  }

  // …and when the app was already running.
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    let theirs = URLContexts.filter { !PulldownCore.shared.open($0.url) }
    if !theirs.isEmpty { super.scene(scene, openURLContexts: theirs) }
  }
}
