#include "security_window_bridge.h"

#include <shellapi.h>
#include <wtsapi32.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include "resource.h"

namespace {
constexpr int kHotkey = 0x4A4D;
constexpr UINT kTrayId = 1;
constexpr UINT kTrayMessage = WM_APP + 73;
constexpr UINT_PTR kIdleTimer = 0x4A4D;
constexpr DWORD kIdleMilliseconds = 10 * 60 * 1000;
constexpr UINT kShow = 1, kLock = 2, kHide = 3, kExit = 4;
}  // namespace

SecurityWindowBridge::SecurityWindowBridge(
    HWND window, HWND view, flutter::BinaryMessenger* messenger)
    : window_(window), view_(view),
      channel_(std::make_unique<flutter::MethodChannel<Value>>(
          messenger, "jiemei/security_window",
          &flutter::StandardMethodCodec::GetInstance())) {
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  channel_->SetMethodCallHandler([this](const flutter::MethodCall<Value>& call,
                                      std::unique_ptr<Result> result) {
    const auto& method = call.method_name();
    if (method == "initialize") {
      Initialize();
      result->Success(Status());
    } else if (!initialized_) {
      result->Error("not_initialized", "Initialize the security lifecycle first");
    } else if (method == "show") {
      Show();
      result->Success();
    } else if (method == "lock" || method == "minimize" || method == "tray" ||
               method == "exit") {
      const auto action = method == "exit" ? Action::kExit :
          method == "tray" ? Action::kHide :
          method == "minimize" ? Action::kMinimize : Action::kLock;
      RequestLock(action, "command", std::shared_ptr<Result>(std::move(result)));
    } else {
      result->NotImplemented();
    }
  });
}

SecurityWindowBridge::~SecurityWindowBridge() {
  *alive_ = false;
  channel_->SetMethodCallHandler(nullptr);
  if (hotkey_) UnregisterHotKey(window_, kHotkey);
  if (session_notifications_) WTSUnRegisterSessionNotification(window_);
  if (idle_timer_) KillTimer(window_, kIdleTimer);
  RemoveTray();
}

void SecurityWindowBridge::Initialize() {
  if (initialized_) return;
  initialized_ = true;
  hotkey_ = RegisterHotKey(window_, kHotkey, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                          'L') != FALSE;
  session_notifications_ =
      WTSRegisterSessionNotification(window_, NOTIFY_FOR_THIS_SESSION) != FALSE;
  idle_timer_ = SetTimer(window_, kIdleTimer, 1000, nullptr) != 0;
  AddTray();
  // A conflict must be visible even before Main wires the warning notifier.
  if (!hotkey_) {
    MessageBoxW(window_, L"Ctrl+Alt+L 未能注册。请使用托盘菜单锁定资料。",
                L"洁美管家", MB_OK | MB_ICONWARNING);
  }
}

SecurityWindowBridge::Value SecurityWindowBridge::Status() const {
  return Value(flutter::EncodableMap{
      {Value("tray"), Value(tray_)}, {Value("hotkey"), Value(hotkey_)},
      {Value("sessionNotifications"), Value(session_notifications_)},
      {Value("idleTimer"), Value(idle_timer_)}});
}

bool SecurityWindowBridge::AddTray() {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!data.hIcon) data.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
  if (!data.hIcon) return false;
  // No account, database name, password, recovery code, or business tooltip.
  wcscpy_s(data.szTip, L"洁美管家");
  // Probe an existing icon before hiding; Explorer may have died before its
  // TaskbarCreated broadcast reaches us. A stale boolean is not a usable tray.
  if (tray_ && Shell_NotifyIconW(NIM_MODIFY, &data)) return true;
  tray_ = false;
  tray_ = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  return tray_;
}

void SecurityWindowBridge::RemoveTray() {
  if (!tray_) return;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  Shell_NotifyIconW(NIM_DELETE, &data);
  tray_ = false;
}

void SecurityWindowBridge::Show() {
  // A user-requested show cancels a pending hide/minimize, but not explicit exit.
  if (locking_ && action_ != Action::kExit) action_ = Action::kLock;
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window_);
  channel_->InvokeMethod("show", nullptr); // Never an unlock notification.
}

void SecurityWindowBridge::TrayMenu() {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kShow, L"显示窗口");
  AppendMenuW(menu, MF_STRING, kLock, L"锁定");
  AppendMenuW(menu, MF_STRING, kHide, L"锁定并收起");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kExit, L"退出");
  POINT point{};
  GetCursorPos(&point);
  SetForegroundWindow(window_);
  const UINT command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                     point.x, point.y, 0, window_, nullptr);
  DestroyMenu(menu);
  PostMessageW(window_, WM_NULL, 0, 0);
  if (command == kShow) Show();
  if (command == kLock) RequestLock(Action::kLock, "tray");
  if (command == kHide) RequestLock(Action::kHide, "tray");
  if (command == kExit) RequestLock(Action::kExit, "exit");
}

void SecurityWindowBridge::RequestLock(Action action, const char* reason,
                                       std::shared_ptr<Result> result) {
  if (exiting_) {
    if (result) result->Error("exiting", "Application is exiting");
    return;
  }
  if (result) waiters_.push_back(std::move(result));
  if (action > action_) action_ = action; // Exit > hide > minimize > lock.
  if (locking_) return;
  locking_ = true;
  // Immediately conceal stale business pixels, including before a restore.
  // This is only visual protection: Dart must actually close native DBs.
  ShowWindow(view_, SW_HIDE);
  const std::weak_ptr<bool> alive = alive_;
  auto success = [this, alive](const Value* value) {
    const auto life = alive.lock();
    if (!life || !*life) return;
    const auto flag = value ? std::get_if<bool>(value) : nullptr;
    CompleteLock(flag && *flag);
  };
  auto failure = [this, alive]() {
    const auto life = alive.lock();
    if (life && *life) CompleteLock(false);
  };
  channel_->InvokeMethod(action_ == Action::kExit ? "exit" : "lock",
      std::make_unique<Value>(flutter::EncodableMap{{Value("reason"), Value(reason)}}),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          success,
          [failure](const std::string&, const std::string&, const Value*) { failure(); },
          failure));
}

void SecurityWindowBridge::CompleteLock(bool success) {
  const auto action = action_;
  auto waiters = std::move(waiters_);
  action_ = Action::kLock;
  locking_ = false;
  bool hidden = false;
  if (success) {
    ShowWindow(view_, SW_SHOWNA); // Dart acknowledged after a locked frame.
    if (action == Action::kHide) {
      hidden = AddTray();
      if (hidden) ShowWindow(window_, SW_HIDE);
      else {
        Show();
        MessageBoxW(window_, L"托盘不可用，资料已锁定，窗口保持显示。",
                    L"洁美管家", MB_OK | MB_ICONWARNING);
      }
    } else if (action == Action::kMinimize) {
      suppress_minimize_ = true;
      ShowWindow(window_, SW_MINIMIZE);
      suppress_minimize_ = false;
    }
  } else if (action != Action::kExit) {
    // Never restore sensitive pixels or falsely claim database cleanup.
    Show();
  }
  for (const auto& result : waiters) {
    if (!success) result->Error("lock_failed", "Vault cleanup did not complete");
    else if (action == Action::kHide && !hidden)
      result->Error("tray_unavailable", "Locked window remains visible");
    else result->Success();
  }
  if (!success && action != Action::kExit) {
    const int response = MessageBoxW(window_,
        L"资料尚未完成锁定，窗口保持受限。点“重试”再次锁定，点“取消”退出软件。",
        L"洁美管家", MB_RETRYCANCEL | MB_ICONERROR);
    if (response == IDRETRY) RequestLock(Action::kLock, "retry");
    else ExitNow();
  } else if (action == Action::kExit) {
    // Explicit exit attempts cleanup, never becomes a hidden live process.
    // OS teardown is the fallback when session cleanup reports an error.
    ExitNow();
  }
}

void SecurityWindowBridge::ExitNow() {
  exiting_ = true;
  RemoveTray();
  DestroyWindow(window_); // True exit; never routes through WM_CLOSE-to-tray.
  // Existing runner handles WM_DESTROY and posts WM_QUIT.
}

std::optional<LRESULT> SecurityWindowBridge::HandleMessage(
    UINT message, WPARAM wparam, LPARAM lparam) {
  // Preserve existing window behavior until Main explicitly attaches a session.
  if (!initialized_) return std::nullopt;
  if (taskbar_created_ != 0 && message == taskbar_created_) {
    tray_ = false; // Explorer discarded the old icon.
    if (!AddTray()) Show(); // A hidden app must not become unreachable.
    channel_->InvokeMethod("status", std::make_unique<Value>(Status()));
    return 0;
  }
  switch (message) {
    case WM_HOTKEY:
      if (wparam == kHotkey) { RequestLock(Action::kLock, "hotkey"); return 0; }
      break;
    case WM_WTSSESSION_CHANGE:
      if (wparam == WTS_SESSION_LOCK || wparam == WTS_SESSION_UNLOCK ||
          wparam == WTS_SESSION_LOGOFF) RequestLock(Action::kLock, "session");
      return 0;
    case WM_POWERBROADCAST:
      if (wparam == PBT_APMSUSPEND || wparam == PBT_APMRESUMEAUTOMATIC ||
          wparam == PBT_APMRESUMESUSPEND || wparam == PBT_APMRESUMECRITICAL)
        RequestLock(Action::kLock, "power");
      return TRUE;
    case WM_SIZE:
      if (wparam == SIZE_MINIMIZED && !suppress_minimize_)
        RequestLock(Action::kLock, "minimize");
      break; // Runner/plugins still resize the Flutter view.
    case WM_CLOSE:
      if (!exiting_) { RequestLock(Action::kHide, "close"); return 0; }
      break;
    case WM_QUERYENDSESSION:
      RequestLock(Action::kLock, "shutdown");
      return TRUE; // Never hold up Windows shutdown waiting for Dart.
    case WM_ENDSESSION:
      if (wparam) ExitNow();
      return 0;
    case WM_TIMER:
      if (wparam == kIdleTimer) {
        LASTINPUTINFO input{sizeof(LASTINPUTINFO), 0};
        if (GetLastInputInfo(&input)) {
          const bool idle = static_cast<DWORD>(GetTickCount() - input.dwTime) >= kIdleMilliseconds;
          if (idle && !idle_locked_) RequestLock(Action::kLock, "idle");
          idle_locked_ = idle;
        }
        return 0;
      }
      break;
    case kTrayMessage:
      if (lparam == WM_LBUTTONDBLCLK) Show();
      else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) TrayMenu();
      return 0;
  }
  return std::nullopt;
}
