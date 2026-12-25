#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <dbghelp.h>

#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <exception>

#include "flutter_window.h"
#include "utils.h"

#pragma comment(lib, "DbgHelp.lib")

// 生成 minidump（含线程调用栈与模块清单，用于定位堆损坏类崩溃）
static void WriteMinidump(EXCEPTION_POINTERS* info, const char* exe_dir) {
  char dump_path[MAX_PATH] = {0};
  SYSTEMTIME t;
  GetLocalTime(&t);
  snprintf(dump_path, sizeof(dump_path),
           "%s\\crash_%02u%02u_%02u%02u%02u.dmp", exe_dir, t.wMonth, t.wDay,
           t.wHour, t.wMinute, t.wSecond);
  HANDLE file =
      CreateFileA(dump_path, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                  FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE)
    return;
  MINIDUMP_EXCEPTION_INFORMATION mei = {GetCurrentThreadId(), info, FALSE};
  MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), file,
                    MiniDumpNormal, &mei, nullptr, nullptr);
  CloseHandle(file);
}

// 未处理异常时把故障模块与地址写入 exe 同目录的 crash.log
static LONG WINAPI WriteCrashLog(EXCEPTION_POINTERS* info) {
  char exe_path[MAX_PATH] = {0};
  GetModuleFileNameA(nullptr, exe_path, MAX_PATH);
  char* sep = strrchr(exe_path, '\\');
  if (sep)
    *sep = '\0';

  HMODULE module = nullptr;
  char module_name[MAX_PATH] = "unknown";
  GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                         GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                     static_cast<LPCSTR>(info->ExceptionRecord->ExceptionAddress),
                     &module);
  if (module)
    GetModuleFileNameA(module, module_name, MAX_PATH);

  char log_path[MAX_PATH] = {0};
  snprintf(log_path, sizeof(log_path), "%s\\crash.log", exe_path);
  FILE* file = nullptr;
  if (fopen_s(&file, log_path, "a") == 0 && file) {
    SYSTEMTIME t;
    GetLocalTime(&t);
    fprintf(file,
            "%04u-%02u-%02u %02u:%02u:%02u code=0x%08lX addr=%p module=%s\r\n",
            t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond,
            info->ExceptionRecord->ExceptionCode,
            info->ExceptionRecord->ExceptionAddress, module_name);
    fclose(file);
  }
  WriteMinidump(info, exe_path);
  return EXCEPTION_CONTINUE_SEARCH;
}

// CRT abort()/terminate() 走 fast-fail，不经过 SetUnhandledExceptionFilter，
// 单独挂钩保证这类崩溃同样落盘
static void WriteAbortLog(const char* kind) {
  char exe_path[MAX_PATH] = {0};
  GetModuleFileNameA(nullptr, exe_path, MAX_PATH);
  char* sep = strrchr(exe_path, '\\');
  if (sep)
    *sep = '\0';
  char log_path[MAX_PATH] = {0};
  snprintf(log_path, sizeof(log_path), "%s\\crash.log", exe_path);
  FILE* file = nullptr;
  if (fopen_s(&file, log_path, "a") == 0 && file) {
    SYSTEMTIME t;
    GetLocalTime(&t);
    fprintf(file, "%04u-%02u-%02u %02u:%02u:%02u kind=%s\r\n", t.wYear, t.wMonth,
            t.wDay, t.wHour, t.wMinute, t.wSecond, kind);
    fclose(file);
  }
}

static void AbortSignalHandler(int) {
  WriteAbortLog("SIGABRT");
  signal(SIGABRT, SIG_DFL);
  raise(SIGABRT);
}

static void TerminateHandler() {
  WriteAbortLog("std::terminate");
  std::abort();
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  SetUnhandledExceptionFilter(WriteCrashLog);
  signal(SIGABRT, AbortSignalHandler);
  std::set_terminate(TerminateHandler);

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

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"媒体下载器", origin, size)) {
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
