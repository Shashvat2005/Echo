#include "flutter_window.h"

#include <optional>
#include <shlobj.h>
#include <shellapi.h>
#include "resource.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kEchoNotification = WM_APP + 23;
NOTIFYICONDATAW Notification(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = 1;
  return data;
}
}  // namespace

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
  auto channel = flutter::MethodChannel<flutter::EncodableValue>(
      flutter_controller_->engine()->messenger(), "echo/files",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* raw = std::get_if<std::string>(call.arguments());
    if (!raw) { result->Error("path", "Missing file path"); return; }
    int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, raw->c_str(),
                                  -1, nullptr, 0);
    if (size < 2) { result->Error("path", "Invalid path"); return; }
    std::wstring path(size, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, raw->c_str(), -1,
                        path.data(), size);
    if (call.method_name() == "requestNotices") {
      result->Success(flutter::EncodableValue(true));
      return;
    }
    if (call.method_name() == "notice") {
      auto data = Notification(GetHandle());
      data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_INFO;
      data.uCallbackMessage = kEchoNotification;
      data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
      data.dwInfoFlags = NIIF_INFO;
      wcscpy_s(data.szInfoTitle, L"Echo scan complete");
      wcsncpy_s(data.szInfo, path.c_str(), _TRUNCATE);
      if (Shell_NotifyIconW(NIM_ADD, &data) || Shell_NotifyIconW(NIM_MODIFY, &data)) {
        result->Success();
      } else {
        result->Error("notice", "Notifications unavailable");
      }
      return;
    }
    if (call.method_name() == "reveal") {
      auto item = ILCreateFromPathW(path.c_str());
      if (item) {
        HRESULT hr = SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
        ILFree(item);
        if (SUCCEEDED(hr)) { result->Success(); return; }
      }
    } else if (call.method_name() == "open") {
      if (reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open", path.c_str(),
          nullptr, nullptr, SW_SHOWNORMAL)) > 32) { result->Success(); return; }
    } else { result->NotImplemented(); return; }
    result->Error("shell", "Windows could not open this path");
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
  auto data = Notification(GetHandle());
  Shell_NotifyIconW(NIM_DELETE, &data);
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
    case kEchoNotification:
      if (lparam == NIN_BALLOONTIMEOUT || lparam == NIN_BALLOONHIDE ||
          lparam == NIN_BALLOONUSERCLICK) {
        auto data = Notification(hwnd);
        Shell_NotifyIconW(NIM_DELETE, &data);
      }
      return 0;
    case WM_GETMINMAXINFO:
      reinterpret_cast<MINMAXINFO*>(lparam)->ptMinTrackSize = {850, 620};
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
