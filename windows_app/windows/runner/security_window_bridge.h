#ifndef RUNNER_SECURITY_WINDOW_BRIDGE_H_
#define RUNNER_SECURITY_WINDOW_BRIDGE_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>
#include <optional>
#include <vector>

// Owned by FlutterWindow, destroyed before its messenger. No plugin dependency.
class SecurityWindowBridge {
 public:
  SecurityWindowBridge(HWND window, HWND view, flutter::BinaryMessenger* messenger);
  ~SecurityWindowBridge();
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  using Value = flutter::EncodableValue;
  using Result = flutter::MethodResult<Value>;
  enum class Action { kLock, kMinimize, kHide, kExit };
  void Initialize();
  Value Status() const;
  bool AddTray();
  void RemoveTray();
  void Show();
  void TrayMenu();
  void RequestLock(Action action, const char* reason,
                   std::shared_ptr<Result> result = nullptr);
  void CompleteLock(bool success);
  void ExitNow();

  HWND window_;
  HWND view_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  // Replies can outlive the runner: never dereference this after destruction.
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  UINT taskbar_created_ = 0;
  bool initialized_ = false;
  bool hotkey_ = false;
  bool session_notifications_ = false;
  bool idle_timer_ = false;
  bool tray_ = false;
  bool locking_ = false;
  bool suppress_minimize_ = false;
  bool idle_locked_ = false;
  bool exiting_ = false;
  Action action_ = Action::kLock;
  std::vector<std::shared_ptr<Result>> waiters_;
};

#endif  // RUNNER_SECURITY_WINDOW_BRIDGE_H_
