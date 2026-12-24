#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <memory>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const UINT activate = RegisterWindowMessageW(L"Booyong.JIEMEI.ActivateWindow");
  const std::unique_ptr<void, decltype(&CloseHandle)> instance_mutex(
      CreateMutexW(nullptr, FALSE, L"Local\\Booyong.JIEMEI.Windows"), CloseHandle);
  if (!activate || !instance_mutex) return EXIT_FAILURE;

  // Keep the mutex owned until thread exit, before another launcher can create
  // a Flutter engine or a tray icon. The primary window may still be starting.
  for (int attempt = 0; ; ++attempt) {
    const DWORD result = WaitForSingleObject(instance_mutex.get(), 0);
    if (result == WAIT_OBJECT_0 || result == WAIT_ABANDONED) break;
    if (result != WAIT_TIMEOUT) return EXIT_FAILURE;
    if (const HWND existing = FindWindowW(Win32Window::kClassName, nullptr)) {
      DWORD pid = 0;
      GetWindowThreadProcessId(existing, &pid);
      if (pid != 0) AllowSetForegroundWindow(pid);
      if (PostMessageW(existing, activate, 0, 0)) return EXIT_SUCCESS;
    }
    if (attempt == 59) return EXIT_SUCCESS;
    Sleep(50);
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, activate);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(L"洁美管家", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
