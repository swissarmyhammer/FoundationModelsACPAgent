#ifndef C_GIT_CONFIG_ISOLATION_H
#define C_GIT_CONFIG_ISOLATION_H

// The library target of the agent imports this header with C++ interop: the functions keep
// their C names.
#ifdef __cplusplus
extern "C" {
#endif

/// Stops libgit2 from reading a git config file of the user or of the system.
///
/// The call starts libgit2 one time and never shuts it down, thus the setting stays for the
/// life of the process. Then it sets the config search path of each level (system, XDG,
/// global and program data) to the empty path. `git_libgit2_opts` is a variadic C function,
/// and Swift cannot call it: this shim calls it.
///
/// In the App Sandbox, libgit2 gets the global config folder from the home of the passwd
/// entry, not from `$HOME`. The sandbox cannot read `~/.gitconfig` there, and
/// `git_remote_create_detached` then fails with `GIT_ENOTFOUND`. A marketplace needs no
/// setting of a git config file.
///
/// @return 0, or the first negative libgit2 error code.
int fmacp_git_isolate_config(void);

/// Reads the config search path of one level, as libgit2 holds it now.
///
/// @param level A `git_config_level_t` value: `GIT_CONFIG_LEVEL_SYSTEM` (2), `..._XDG` (3),
///   `..._GLOBAL` (4) or `..._PROGRAMDATA` (1).
/// @param buffer The buffer that gets the path, with a terminating zero.
/// @param size The size of the buffer, in bytes.
/// @return The length of the path, or a negative libgit2 error code, or -1 when the path does not
///   fit in the buffer.
long fmacp_git_config_search_path(int level, char *buffer, unsigned long size);

#ifdef __cplusplus
}
#endif

#endif
