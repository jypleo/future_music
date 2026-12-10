#include "flutter_window.h"

#include <optional>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  qq_auth_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "futuremusic/qq_music_auth",
      &flutter::StandardMethodCodec::GetInstance());
  qq_auth_channel_->SetMethodCallHandler([](
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    if (call.method_name() != "open") { result->NotImplemented(); return; }
    const auto* args = call.arguments()
        ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    if (!args) { result->Success(flutter::EncodableValue(false)); return; }
    const auto found = args->find(flutter::EncodableValue("url"));
    const auto* url = found == args->end() ? nullptr
        : std::get_if<std::string>(&found->second);
    // Only open the expected QQ Music authorization route, never a shell command.
    if (!url || url->rfind("qqmusic://qq.com/ui/openUrl?", 0) != 0) {
      result->Success(flutter::EncodableValue(false)); return;
    }
    const auto opened = reinterpret_cast<INT_PTR>(ShellExecuteA(
        nullptr, "open", url->c_str(), nullptr, nullptr, SW_SHOWNORMAL));
    result->Success(flutter::EncodableValue(opened > 32));
  });
  app_update_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "futuremusic/app_update",
      &flutter::StandardMethodCodec::GetInstance());
  app_update_channel_->SetMethodCallHandler([](
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    if (call.method_name() != "openUrl") { result->NotImplemented(); return; }
    const auto* args = call.arguments()
        ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    if (!args) { result->Success(flutter::EncodableValue(false)); return; }
    const auto found = args->find(flutter::EncodableValue("url"));
    const auto* url = found == args->end() ? nullptr
        : std::get_if<std::string>(&found->second);
    // 仅允许打开 FutureMusic 官方更新仓库或加速代理链接。
    const bool allowed = url && (
        url->rfind("https://github.com/jypleo/future_music", 0) == 0 ||
        url->rfind("https://gh-proxy.com/https://github.com/jypleo/future_music", 0) == 0);
    if (!allowed) {
      result->Success(flutter::EncodableValue(false)); return;
    }
    const auto opened = reinterpret_cast<INT_PTR>(ShellExecuteA(
        nullptr, "open", url->c_str(), nullptr, nullptr, SW_SHOWNORMAL));
    result->Success(flutter::EncodableValue(opened > 32));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  qq_auth_channel_.reset();
  app_update_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_GETMINMAXINFO: {
      auto* bounds = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = static_cast<double>(GetDpiForWindow(hwnd)) / 96.0;
      bounds->ptMinTrackSize.x = static_cast<LONG>(760 * scale);
      bounds->ptMinTrackSize.y = static_cast<LONG>(600 * scale);
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
