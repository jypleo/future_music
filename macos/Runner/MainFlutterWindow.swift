import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = NSRect(x: 0, y: 0, width: 1200, height: 800)
    self.minSize = NSSize(width: 760, height: 600)
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.center()
    self.delegate = self

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(name: "futuremusic/qq_music_auth",
                                      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "open" else { result(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any],
            let text = args["url"] as? String,
            let url = URL(string: text), url.scheme == "qqmusic",
            url.host == "qq.com", url.path == "/ui/openUrl" else { result(false); return }
      result(NSWorkspace.shared.open(url))
    }

    let sodaVerifyChannel = FlutterMethodChannel(
      name: "futuremusic/soda_verify",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    sodaVerifyChannel.setMethodCallHandler { call, result in
      guard call.method == "open" else { result(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any],
            let text = args["url"] as? String,
            let url = URL(string: text),
            url.scheme == "http",
            url.host == "127.0.0.1",
            url.path == "/security_host.html" else { result(false); return }
      result(NSWorkspace.shared.open(url))
    }

    let updateChannel = FlutterMethodChannel(
      name: "futuremusic/app_update",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    updateChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getVersion":
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let buildStr = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        result(["version": version, "buildNumber": Int(buildStr) ?? 0])
      case "openUrl":
        guard let args = call.arguments as? [String: Any],
              let text = args["url"] as? String,
              (text.hasPrefix("https://github.com/jypleo/future_music") ||
               text.hasPrefix("https://gh-proxy.com/https://github.com/jypleo/future_music")),
              let url = URL(string: text) else {
          result(false)
          return
        }
        result(NSWorkspace.shared.open(url))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  // 点击窗口关闭按钮时隐藏到后台继续播放，不销毁窗口或退出应用；按 Cmd+Q 可正常退出。
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    sender.orderOut(nil)
    return false
  }
}
