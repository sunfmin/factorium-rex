#include <stdint.h>

#ifdef _WIN32
#include <process.h>
#include <windows.h>

int32_t factorium_rex_getpid(void) {
  return (int32_t)_getpid();
}

int32_t factorium_rex_pid_alive(int32_t pid) {
  if (pid <= 0) return 0;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
  if (h == NULL) {
    return GetLastError() == ERROR_ACCESS_DENIED ? 1 : 0;
  }
  DWORD code = 0;
  int32_t alive =
      (GetExitCodeProcess(h, &code) && code == STILL_ACTIVE) ? 1 : 0;
  CloseHandle(h);
  return alive;
}
#else
#include <errno.h>
#include <signal.h>
#include <unistd.h>

int32_t factorium_rex_getpid(void) {
  return (int32_t)getpid();
}

int32_t factorium_rex_pid_alive(int32_t pid) {
  if (pid <= 0) return 0;
  if (kill((pid_t)pid, 0) == 0) return 1;
  return errno == EPERM ? 1 : 0;
}
#endif
