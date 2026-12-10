import Flutter
import SafariServices
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(name: "futuremusic/qq_music_auth",
                                      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "open" else { result(FlutterMethodNotImplemented); return }
      guard let arguments = call.arguments as? [String: Any],
            let text = arguments["url"] as? String,
            let url = URL(string: text), url.scheme == "qqmusic",
            url.host == "qq.com", url.path == "/ui/openUrl" else { result(false); return }
      UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
    }

    // 汽水音乐二次验证本机桥接页通道：仅允许本机 127.0.0.1/security_host.html，用应用内 Safari 弹窗打开以保持本机服务活跃。
    let sodaVerifyChannel = FlutterMethodChannel(
      name: "futuremusic/soda_verify",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    sodaVerifyChannel.setMethodCallHandler { call, result in
      guard call.method == "open" else { result(FlutterMethodNotImplemented); return }
      guard let arguments = call.arguments as? [String: Any],
            let text = arguments["url"] as? String,
            let url = URL(string: text),
            url.scheme == "http",
            url.host == "127.0.0.1",
            url.path == "/security_host.html" else { result(false); return }
      DispatchQueue.main.async {
        guard let root = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .flatMap({ $0.windows })
          .first(where: { $0.isKeyWindow })?.rootViewController else {
          UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
          return
        }
        var top = root
        while let presented = top.presentedViewController {
          top = presented
        }
        let safari = SFSafariViewController(url: url)
        safari.modalPresentationStyle = .pageSheet
        top.present(safari, animated: true) { result(true) }
      }
    }

    // 应用版本查询与 GitHub 更新页跳转通道（仅放行本仓库及 gh-proxy 加速地址）。
    let updateChannel = FlutterMethodChannel(
      name: "futuremusic/app_update",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    updateChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getVersion":
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let buildStr = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        result(["version": version, "buildNumber": Int(buildStr) ?? 0])
      case "openUrl":
        guard let arguments = call.arguments as? [String: Any],
              let text = arguments["url"] as? String,
              (text.hasPrefix("https://github.com/jypleo/future_music") ||
               text.hasPrefix("https://gh-proxy.com/https://github.com/jypleo/future_music")),
              let url = URL(string: text) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
