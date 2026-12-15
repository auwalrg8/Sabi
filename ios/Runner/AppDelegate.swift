import Flutter
import UIKit
import FirebaseCore
import FirebaseMessaging

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Configure Firebase
    FirebaseApp.configure()
    
    // Set FCM messaging delegate
    Messaging.messaging().delegate = self
    
    // Request notification permissions for iOS 10+
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
      let authOptions: UNAuthorizationOptions = [.alert, .badge, .sound]
      UNUserNotificationCenter.current().requestAuthorization(
        options: authOptions,
        completionHandler: { _, _ in }
      )
    } else {
      let settings: UIUserNotificationSettings =
        UIUserNotificationSettings(types: [.alert, .badge, .sound], categories: nil)
      application.registerUserNotificationSettings(settings)
    }
    
    application.registerForRemoteNotifications()
    
    GeneratedPluginRegistrant.register(with: self)
    registerBackgroundChannel()
    registerSakoInboundChannel()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Sako: sako://claim#SAKO1... (Info.plist CFBundleURLTypes). Handed to
  // Dart, which ignores it unless SABI_SAKO_BETA is on. Never logged.
  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme?.lowercased() == "sako" {
      SakoInbox.shared.put(source: "link", text: url.absoluteString)
      return true
    }
    return super.application(app, open: url, options: options)
  }
  
  // Handle FCM token refresh
  override func application(_ application: UIApplication, 
                          didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    Messaging.messaging().apnsToken = deviceToken
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }
}

// MARK: - com.sabiwallet.app/background (mirrors MainActivity.kt)
extension AppDelegate {
  /// Same channel and method names as Android's MainActivity. Only
  /// `setSecureScreen` does something on iOS; `moveToBackground` has no iOS
  /// equivalent (apps can't send themselves to the background).
  func registerBackgroundChannel() {
    guard let registrar = self.registrar(forPlugin: "SabiBackgroundChannel") else { return }
    let channel = FlutterMethodChannel(
      name: "com.sabiwallet.app/background",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setSecureScreen":
        let args = call.arguments as? [String: Any]
        let secure = args?["secure"] as? Bool ?? false
        DispatchQueue.main.async {
          SecureScreenShield.shared.setEnabled(secure)
          result(true)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// MARK: - com.sabiwallet.app/sako_inbound (mirrors MainActivity.kt / SakoInbox)
extension AppDelegate {
  /// `takePending` returns the last `sako:` URL once. `setInboundEnabled` is
  /// Android-only (the URL scheme is static on iOS). No share extension yet
  /// (deferred) and no Universal Links until the domain exists.
  func registerSakoInboundChannel() {
    guard let registrar = self.registrar(forPlugin: "SakoInboundChannel") else { return }
    let channel = FlutterMethodChannel(
      name: "com.sabiwallet.app/sako_inbound",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "takePending":
        result(SakoInbox.shared.take())
      case "setInboundEnabled":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    SakoInbox.shared.channel = channel
  }
}

/// Holds at most one inbound Sako text in memory until Dart takes it.
final class SakoInbox {
  static let shared = SakoInbox()
  static let maxChars = 64 * 1024

  private var pending: [String: String]?
  var channel: FlutterMethodChannel?

  func put(source: String, text: String) {
    pending = ["source": source, "text": String(text.prefix(SakoInbox.maxChars))]
    channel?.invokeMethod("inboundAvailable", arguments: nil)
  }

  func take() -> [String: String]? {
    let p = pending
    pending = nil
    return p
  }
}

// MARK: - Screenshot / recording shield (iOS stand-in for FLAG_SECURE)

/// While enabled (a recovery phrase is on screen), covers the app with an
/// opaque view when:
/// - the screen is being recorded, mirrored or AirPlayed
///   (`UIScreen.isCaptured`), and
/// - the app stops being active (app switcher snapshot, Control Centre,
///   incoming call, going to the background).
///
/// iOS has no public API to block a screenshot: the shield can't stop one
/// taken while the words are visible and active. The "secure text field
/// layer" trick (re-parenting the window's layer into a secure UITextField)
/// is deliberately not used: it moves the whole Flutter view for the rest
/// of the app's life, can't be cleanly undone and relies on private
/// behaviour that has changed between iOS versions.
final class SecureScreenShield {
  static let shared = SecureScreenShield()

  private var enabled = false
  private var overlay: UIView?
  private var observers: [NSObjectProtocol] = []

  func setEnabled(_ on: Bool) {
    dispatchPrecondition(condition: .onQueue(.main))
    guard on != enabled else { return }
    enabled = on
    if on {
      observe()
      update()
    } else {
      observers.forEach { NotificationCenter.default.removeObserver($0) }
      observers.removeAll()
      hide()
    }
  }

  private func observe() {
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.show() },
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.show() },
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.update() },
      center.addObserver(
        forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.update() },
    ]
  }

  private var window: UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first(where: { $0.isKeyWindow }) ?? windows.first
  }

  private func update() {
    guard enabled else { return }
    let captured = window?.screen.isCaptured ?? UIScreen.main.isCaptured
    if captured || UIApplication.shared.applicationState != .active {
      show()
    } else {
      hide()
    }
  }

  private func show() {
    guard enabled, overlay == nil, let window = window else { return }
    // Fully opaque (not a blur), so nothing of the words shows through.
    let cover = UIView(frame: window.bounds)
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.backgroundColor = .black
    let label = UILabel()
    label.text = "Hidden for your security"
    label.textColor = .white
    label.font = .preferredFont(forTextStyle: .headline)
    label.translatesAutoresizingMaskIntoConstraints = false
    cover.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
    ])
    window.addSubview(cover)
    overlay = cover
  }

  private func hide() {
    overlay?.removeFromSuperview()
    overlay = nil
  }
}

// MARK: - MessagingDelegate
extension AppDelegate: MessagingDelegate {
  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    print("Firebase FCM token: \(String(describing: fcmToken))")
    
    let dataDict: [String: String] = ["token": fcmToken ?? ""]
    NotificationCenter.default.post(
      name: Notification.Name("FCMToken"),
      object: nil,
      userInfo: dataDict
    )
  }
}
