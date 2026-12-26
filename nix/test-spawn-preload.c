/* An exit handler in kwm, for test-spawn.sh (CF7).
 *
 * LD_PRELOAD loads this library. In kwm (the program .kwm-wrapped, or kwm),
 * it registers an exit handler (atexit). When the handler runs in a process
 * other than kwm, that is, in a forked copy of kwm, it writes the process ID
 * of the copy to the file in KWM_TEST_EXIT_LOG. A copy that exits with
 * _exit does not run the handler. The file KWM_TEST_EXIT_LOG.kwm gets
 * the process ID of kwm. In other programs the library does nothing. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static pid_t kwm_pid;
static char log_path[PATH_MAX];

static void handler(void) {
  if (getpid() == kwm_pid)
    return;
  int fd = open(log_path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0)
    return;
  dprintf(fd, "%d\n", (int)getpid());
  close(fd);
}

__attribute__((constructor)) static void init(void) {
  const char *path = getenv("KWM_TEST_EXIT_LOG");
  if (path == NULL || strlen(path) >= sizeof(log_path))
    return;

  char exe[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
  if (n < 0)
    return;
  exe[n] = '\0';
  const char *name = strrchr(exe, '/');
  name = name ? name + 1 : exe;
  if (strcmp(name, ".kwm-wrapped") != 0 && strcmp(name, "kwm") != 0)
    return;

  strcpy(log_path, path);
  kwm_pid = getpid();
  atexit(handler);

  /* The test checks that kwm has the handler: <log>.kwm holds its ID. */
  char kwm_path[PATH_MAX + 8];
  snprintf(kwm_path, sizeof(kwm_path), "%s.kwm", path);
  int fd = open(kwm_path, O_WRONLY | O_TRUNC | O_CREAT | O_CLOEXEC, 0644);
  if (fd >= 0) {
    dprintf(fd, "%d\n", (int)kwm_pid);
    close(fd);
  }
}
