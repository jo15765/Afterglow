#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cwchar>

#include "desktop_tray.h"
#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Started by Start with Windows (V-Musik server, desktop_tray.h).
  const bool background =
      command_line != nullptr && std::wcsstr(command_line, L"--background");

  // A VesperTV already sits in the notification area (its V-Musik server):
  // a second one would share its databases and its port. Show that one.
  if (HANDLE tray = ::OpenMutexW(SYNCHRONIZE, FALSE, kVesperTrayMutex)) {
    ::CloseHandle(tray);
    HWND other = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"VesperTV");
    if (other != nullptr) {
      if (!background) {
        DWORD pid = 0;
        ::GetWindowThreadProcessId(other, &pid);
        ::AllowSetForegroundWindow(pid);
        ::PostMessageW(other, kVesperShowMessage, 0, 0);
      }
      return EXIT_SUCCESS;
    }
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.SetStartHidden(background);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"VesperTV", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
