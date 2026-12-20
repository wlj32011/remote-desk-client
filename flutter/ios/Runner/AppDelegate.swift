import UIKit
import Flutter
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var pendingOptions: [UIApplication.LaunchOptionsKey: Any]?
  private var flutterEngine: FlutterEngine?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    traceLaunch("application")
    do {
      try AVAudioSession.sharedInstance().setCategory(.ambient)
    } catch {
      NSLog("Could not configure remote audio mixing")
    }
    // Keep the native entry points in the device and simulator executables.
    dummy_method_to_enforce_bundling()
    session_get_rgba(nil, 0)
    pendingOptions = launchOptions
    traceLaunch("native-ready")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // This single-window application owns one engine. Set up its window before
  // registering plugins so that UIKit and the Flutter registry share the same
  // controller. A reconnect must not register the plugins a second time.
  func connect(_ scene: UIWindowScene, launchURL: URL?) -> UIWindow {
    traceLaunch("scene")
    let firstConnection = flutterEngine == nil
    let engine = flutterEngine ?? FlutterEngine(name: "bilin")
    if firstConnection {
      flutterEngine = engine
      traceLaunch("engine-created")
      let started = engine.run()
      traceLaunch(started ? "engine-running" : "engine-failed")
    }
    let screen = UIWindow(windowScene: scene)
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    screen.rootViewController = controller
    self.window = screen
    traceLaunch("controller")
    if firstConnection {
      GeneratedPluginRegistrant.register(with: engine)
      var options = pendingOptions ?? [:]
      pendingOptions = nil
      if let url = launchURL { options[.url] = url }
      // Forward the initial URL to newly registered lifecycle listeners.
      _ = super.application(UIApplication.shared, didFinishLaunchingWithOptions: options)
    } else if let url = launchURL {
      _ = application(UIApplication.shared, open: url, options: [:])
    }
    traceLaunch("plugins-ready")
    return screen
  }

  func disconnect(_ screen: UIWindow?) {
    guard let screen = screen, window === screen else { return }
    screen.rootViewController = nil
    window = nil
  }

  private func traceLaunch(_ step: String) {
    #if targetEnvironment(simulator)
    FileHandle.standardError.write(Data("BiLinLaunch: \(step)\n".utf8))
    #endif
  }
}
