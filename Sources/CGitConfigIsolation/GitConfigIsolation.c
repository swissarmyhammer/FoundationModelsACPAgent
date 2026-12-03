#include "CGitConfigIsolation.h"

#include <git2.h>
#include <string.h>

int fmacp_git_isolate_config(void) {
  int status = git_libgit2_init();
  if (status < 0) {
    return status;
  }
  const int levels[] = {
      GIT_CONFIG_LEVEL_SYSTEM,
      GIT_CONFIG_LEVEL_XDG,
      GIT_CONFIG_LEVEL_GLOBAL,
      GIT_CONFIG_LEVEL_PROGRAMDATA,
  };
  for (unsigned long index = 0; index < sizeof(levels) / sizeof(levels[0]); index++) {
    status = git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, levels[index], "");
    if (status < 0) {
      return status;
    }
  }
  return 0;
}

long fmacp_git_config_search_path(int level, char *buffer, unsigned long size) {
  git_buf path = GIT_BUF_INIT;
  int status = git_libgit2_opts(GIT_OPT_GET_SEARCH_PATH, level, &path);
  if (status < 0) {
    return status;
  }
  long length = (long)path.size;
  if (path.size + 1 > size) {
    git_buf_dispose(&path);
    return -1;
  }
  if (path.size > 0) {
    memcpy(buffer, path.ptr, path.size);
  }
  buffer[path.size] = 0;
  git_buf_dispose(&path);
  return length;
}
