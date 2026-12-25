#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int len = MultiByteToWideChar(
      CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring wide(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      wide.data(), len);
  return wide;
}

uint64_t FileTimeToUint64(const FILETIME& ft) {
  return (static_cast<uint64_t>(ft.dwHighDateTime) << 32) |
         static_cast<uint64_t>(ft.dwLowDateTime);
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

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "guidos_jukebox/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        HWND hwnd = GetHandle();
        if (method == "startDrag") {
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          const bool was_max = IsZoomed(hwnd) != 0;
          ShowWindow(hwnd, was_max ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(!was_max));
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "openUrl") {
          const auto* args = call.arguments();
          if (args != nullptr && std::holds_alternative<std::string>(*args)) {
            const std::string url = std::get<std::string>(*args);
            if (url.rfind("https://", 0) == 0 ||
                url.rfind("http://", 0) == 0) {
              const std::wstring wide = Utf8ToWide(url);
              if (!wide.empty()) {
                ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr, nullptr,
                              SW_SHOWNORMAL);
              }
            }
          }
          result->Success();
        } else if (method == "copyImageToClipboard") {
          bool copied = false;
          const auto* args = call.arguments();
          if (args != nullptr &&
              std::holds_alternative<flutter::EncodableMap>(*args)) {
            const auto& map = std::get<flutter::EncodableMap>(*args);
            const auto w_it = map.find(flutter::EncodableValue("width"));
            const auto h_it = map.find(flutter::EncodableValue("height"));
            const auto rgba_it = map.find(flutter::EncodableValue("rgba"));
            if (w_it != map.end() && h_it != map.end() &&
                rgba_it != map.end() &&
                std::holds_alternative<int32_t>(w_it->second) &&
                std::holds_alternative<int32_t>(h_it->second) &&
                std::holds_alternative<std::vector<uint8_t>>(rgba_it->second)) {
              const int32_t width = std::get<int32_t>(w_it->second);
              const int32_t height = std::get<int32_t>(h_it->second);
              const auto& rgba = std::get<std::vector<uint8_t>>(rgba_it->second);
              const size_t expected =
                  static_cast<size_t>(width) * static_cast<size_t>(height) * 4;
              if (width > 0 && height > 0 && rgba.size() == expected) {
                const size_t total_size = sizeof(BITMAPINFOHEADER) + expected;
                HGLOBAL hMem = GlobalAlloc(GMEM_MOVEABLE, total_size);
                if (hMem != nullptr) {
                  auto* dst = static_cast<uint8_t*>(GlobalLock(hMem));
                  if (dst != nullptr) {
                    BITMAPINFOHEADER bih{};
                    bih.biSize = sizeof(BITMAPINFOHEADER);
                    bih.biWidth = width;
                    bih.biHeight = height;  // positive = bottom-up DIB
                    bih.biPlanes = 1;
                    bih.biBitCount = 32;
                    bih.biCompression = BI_RGB;
                    bih.biSizeImage = static_cast<DWORD>(expected);
                    std::memcpy(dst, &bih, sizeof(BITMAPINFOHEADER));

                    auto* pixels = dst + sizeof(BITMAPINFOHEADER);
                    const size_t row_bytes = static_cast<size_t>(width) * 4;
                    for (int32_t y = 0; y < height; ++y) {
                      const size_t src_row = static_cast<size_t>(y) * row_bytes;
                      const size_t dst_row =
                          static_cast<size_t>(height - 1 - y) * row_bytes;
                      for (int32_t x = 0; x < width; ++x) {
                        const size_t si = src_row + static_cast<size_t>(x) * 4;
                        const size_t di = dst_row + static_cast<size_t>(x) * 4;
                        const uint32_t r = rgba[si];
                        const uint32_t g = rgba[si + 1];
                        const uint32_t b = rgba[si + 2];
                        const uint32_t a = rgba[si + 3];
                        const uint32_t inv_a = 255 - a;
                        pixels[di] =
                            static_cast<uint8_t>((b * a + 255 * inv_a) / 255);
                        pixels[di + 1] =
                            static_cast<uint8_t>((g * a + 255 * inv_a) / 255);
                        pixels[di + 2] =
                            static_cast<uint8_t>((r * a + 255 * inv_a) / 255);
                        pixels[di + 3] = 255;
                      }
                    }
                    GlobalUnlock(hMem);

                    if (OpenClipboard(hwnd)) {
                      EmptyClipboard();
                      if (SetClipboardData(CF_DIB, hMem) != nullptr) {
                        copied = true;
                        hMem = nullptr;  // Owned by the system now.
                      }
                      CloseClipboard();
                    }
                  }
                  if (hMem != nullptr) {
                    GlobalFree(hMem);
                  }
                }
              }
            }
          }
          result->Success(flutter::EncodableValue(copied));
        } else if (method == "revealInExplorer") {
          bool revealed = false;
          const auto* args = call.arguments();
          if (args != nullptr && std::holds_alternative<std::string>(*args)) {
            std::wstring wide = Utf8ToWide(std::get<std::string>(*args));
            if (!wide.empty()) {
              std::replace(wide.begin(), wide.end(), L'/', L'\\');
              PIDLIST_ABSOLUTE pidl = ILCreateFromPathW(wide.c_str());
              if (pidl != nullptr) {
                const HRESULT hr =
                    SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0);
                ILFree(pidl);
                revealed = SUCCEEDED(hr);
              }
            }
          }
          result->Success(flutter::EncodableValue(revealed));
        } else if (method == "getSystemCpuUsage") {
          FILETIME idle_ft{};
          FILETIME kernel_ft{};
          FILETIME user_ft{};
          double usage = 0.0;
          if (GetSystemTimes(&idle_ft, &kernel_ft, &user_ft)) {
            const uint64_t cur_idle = FileTimeToUint64(idle_ft);
            const uint64_t cur_kernel = FileTimeToUint64(kernel_ft);
            const uint64_t cur_user = FileTimeToUint64(user_ft);
            if (!has_prev_cpu_sample_) {
              prev_cpu_idle_ = cur_idle;
              prev_cpu_kernel_ = cur_kernel;
              prev_cpu_user_ = cur_user;
              has_prev_cpu_sample_ = true;
            } else {
              const uint64_t delta_idle = cur_idle - prev_cpu_idle_;
              const uint64_t delta_kernel = cur_kernel - prev_cpu_kernel_;
              const uint64_t delta_user = cur_user - prev_cpu_user_;
              prev_cpu_idle_ = cur_idle;
              prev_cpu_kernel_ = cur_kernel;
              prev_cpu_user_ = cur_user;
              // On Windows, kernelTime includes idleTime.
              const uint64_t total = delta_kernel + delta_user;
              if (total > 0) {
                const uint64_t busy =
                    (total > delta_idle) ? (total - delta_idle) : 0;
                usage = std::clamp(
                    static_cast<double>(busy) / static_cast<double>(total), 0.0,
                    1.0);
              }
            }
          }
          result->Success(flutter::EncodableValue(usage));
        } else if (method == "setKeepAwake") {
          bool enabled = false;
          const auto* args = call.arguments();
          if (args != nullptr && std::holds_alternative<bool>(*args)) {
            enabled = std::get<bool>(*args);
          }
          const EXECUTION_STATE flags =
              enabled ? (ES_CONTINUOUS | ES_SYSTEM_REQUIRED |
                         ES_DISPLAY_REQUIRED)
                      : ES_CONTINUOUS;
          const EXECUTION_STATE prev = SetThreadExecutionState(flags);
          result->Success(flutter::EncodableValue(prev != 0));
        } else {
          result->NotImplemented();
        }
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
  SetThreadExecutionState(ES_CONTINUOUS);
  window_channel_ = nullptr;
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
