import CryptoKit
import Foundation
import FoundationModelsCodeContext
import FoundationModelsRouter
import Marketplace
import ULID

/// The one home of a host (task ^98a44n7): each folder outside the project
/// that the agent reads or writes comes from it.
///
/// A home has two roots:
///
/// - ``synced``: the data of the user that must follow the user from device
///   to device. The user layer of each settings stack (`config.yaml`,
///   `Instructions.md`, the skills, the agents and the rules) is in it.
///   The XDG preset also puts the projects folder (``projectsDirectory``)
///   in it.
/// - ``local``: the state of this machine, which never syncs. The hook data
///   (the snapshot timelines point into a local git checkout), the caches,
///   and the machine state of each project (``projectStateDirectory(of:)``)
///   are in it.
///
/// The host chooses the home. The `acp-agent` CLI uses the XDG preset
/// ``makeXDG(name:environment:)``, which keeps the folders that the CLI always
/// used. An app gives its own two roots and its projects folder with
/// ``makeCustom(synced:local:projects:)``, for example two folders in its
/// iCloud container and a folder in Application Support. This package holds
/// no app path.
///
/// The session data of a project stays in the project folder: the
/// transcripts in `<cwd>/.<name>/transcripts`, and the session layer of the
/// settings in `<cwd>/.<name>/config.yaml`.
public struct AgentHome: Sendable, Equatable {
  /// Where the user layer of each settings stack is in the home.
  enum SettingsLayout: Sendable, Equatable {
    /// The XDG layout of the CLI: the user layer of each kind is the
    /// folder of its own dotfolder name in the XDG configuration home,
    /// `<configHome>/<dotfolder>/`.
    case xdg(configHome: URL)

    /// The layout of a host root: each user layer is in ``synced``. The
    /// configuration and the agents are in the root itself, and the skills
    /// in `skills/`. The rules are in `Rules/` next to the root
    /// (``SettingsFolders``, D63).
    case rooted
  }

  // MARK: - Constants

  /// The folder of the projects in ``synced`` for the XDG preset, and the
  /// folder of the machine state of the projects in ``local``. A caller
  /// that builds a custom home with the same layout as the XDG preset uses
  /// this name for the `projects:` folder of
  /// ``makeCustom(synced:local:projects:)``.
  public static let projectsFolderName = "projects"

  /// The folder of the hook data in ``local``.
  static let hooksFolderName = "hooks"

  /// The folder of the skills marketplace cache in the local root of a
  /// custom home.
  static let skillsMarketplaceFolderName = "skills-marketplace"

  /// The folder of the model cache in the local root of a custom home.
  static let modelsFolderName = "models"

  /// The folder, in ``local``, of the record of the reasoning effort levels
  /// of each loaded model (``reasoningEffortLevelsFile``).
  static let reasoningEffortFolderName = "reasoning-effort"

  /// The name of the file of the record of the reasoning effort levels
  /// (``reasoningEffortLevelsFile``).
  static let reasoningEffortLevelsFileName = "levels.json"

  /// The folder, in ``local``, of the record of the addresses of the
  /// secrets (``secretAddressesFile``).
  static let secretsFolderName = "secrets"

  /// The name of the file of the record of the addresses of the secrets
  /// (``secretAddressesFile``).
  static let secretAddressesFileName = "addresses.json"

  /// The folder of the metadata cache of the router in the local root of a
  /// custom home.
  static let routerFolderName = "router"

  /// The folder of the install record of the language servers in the local
  /// root of a custom home.
  static let languageServersFolderName = "language-servers"

  /// The folder of the shell store in the state folder of a project.
  static let shellFolderName = "shell"

  /// The folder of the code context index in the state folder of a project.
  static let codeContextFolderName = "code-context"

  /// The folder of the transcript search indexes in ``local`` (D207).
  static let sessionSearchFolderName = "session-search"

  /// The folder of the transcript search index of this server in the session search folder.
  static let serverSessionSearchFolderName = "server"

  /// The folder of the transcript search index of a client app in the session search folder.
  static let clientSessionSearchFolderName = "client"

  /// The name of the folder of the index files of the external sessions, in ``local``.
  static let externalSessionsFolderName = "external-sessions"

  /// The environment key of the base directory of the user configuration
  /// files, in the XDG Base Directory specification.
  static let configHomeEnvironmentKey = "XDG_CONFIG_HOME"

  /// The base directory of the user configuration files when
  /// `XDG_CONFIG_HOME` is not an absolute path, relative to the home
  /// directory.
  static let defaultConfigHomePath = ".config"

  /// The environment key of the base directory of the user data files, in
  /// the XDG Base Directory specification.
  static let dataHomeEnvironmentKey = "XDG_DATA_HOME"

  /// The base directory of the user data files when `XDG_DATA_HOME` is not
  /// an absolute path, relative to the home directory.
  static let defaultDataHomePath = ".local/share"

  /// The format of one byte of the project key: two lowercase hexadecimal
  /// digits.
  private static let digestByteFormat = "%02x"

  // MARK: - Stored state

  /// The root of the data that follows the user.
  public let synced: URL

  /// The root of the state of this machine.
  public let local: URL

  /// The projects folder: the folder of the project store of the host
  /// (Router `ProjectStore`, task ^am394r2), one file for each project.
  /// The XDG preset puts it in ``synced``. A custom home puts it in the
  /// folder that the host gives, which can be outside ``synced``.
  public let projectsDirectory: URL

  /// The folder where the hooks keep their data. The snapshot timeline of
  /// each session goes into its `snapshot` folder.
  public let hooksDirectory: URL

  /// The cache folder of the skills marketplace store of each session. The
  /// marketplace agents come from the same store.
  public let skillsMarketplaceCacheDirectory: URL

  /// The Hugging Face hub cache folder of the models. A live router
  /// downloads each model into it, and `doctor` prices the downloads
  /// against it.
  public let modelCacheDirectory: URL

  /// The metadata cache folder of the router (`Router.init(cacheDir:)`),
  /// or `nil` for the folder that the router chooses itself. The XDG
  /// preset gives `nil`, thus the CLI keeps the folder of today.
  public let routerCacheDirectory: URL?

  /// The folder of the install record of the language servers of the code
  /// context (`LspAutoInstall.failureRecordDirectory`), or `nil` for no
  /// record. The XDG preset gives the default folder of the code context,
  /// thus the CLI keeps the folder of today.
  public let languageServerInstallRecordDirectory: URL?

  /// Where the user layer of each settings stack is.
  let settingsLayout: SettingsLayout

  /// The file of the Pinned and Recent lists of this server
  /// (`JSONFileSessionUsageStore` of Router): `sessions/usage.json` in
  /// ``local``. The lists are the state of this machine, thus they never
  /// sync and are not in the recording of a session (D118 (e)).
  public var sessionUsageFile: URL {
    local.appendingPathComponent("sessions", isDirectory: true)
      .appendingPathComponent("usage.json", isDirectory: false)
  }

  /// The file of the reasoning effort levels of each model that an agent of
  /// this machine loaded (``ReasoningEffortLevelsRecord``, D218):
  /// `reasoning-effort/levels.json` in ``local``. The file is not in the
  /// model cache folder, because a cache of a host can be that folder. The
  /// levels come from the probe of each load on this machine, thus they
  /// never sync.
  public var reasoningEffortLevelsFile: URL {
    local.appendingPathComponent(Self.reasoningEffortFolderName, isDirectory: true)
      .appendingPathComponent(Self.reasoningEffortLevelsFileName, isDirectory: false)
  }

  /// The file of the record of the addresses of the secrets
  /// (``SecretAddressBook``, card ^m9df7c5): `secrets/addresses.json` in
  /// ``local``. The record is the state of this machine, thus it never
  /// syncs: a second Mac makes its own record. It is not in
  /// `config.yaml` and not in a project folder.
  public var secretAddressesFile: URL {
    local.appendingPathComponent(Self.secretsFolderName, isDirectory: true)
      .appendingPathComponent(Self.secretAddressesFileName, isDirectory: false)
  }

  /// The folder of the transcript search index of this server (D207): the
  /// `server` folder of `session-search` in ``local``. The searcher of the
  /// index of the sessions that this server records keeps its stored catalog
  /// and its vectors there, and no other file.
  public var serverSessionSearchDirectory: URL {
    sessionSearchDirectory.appendingPathComponent(
      Self.serverSessionSearchFolderName, isDirectory: true)
  }

  /// The folder of the index files of the external sessions of this server (D212, section
  /// 4.1): `external-sessions` in ``local``. ``ExternalSessionIndex`` keeps one file there for
  /// each source agent, `<source>.jsonl`. The folder is the state of this machine, thus it
  /// never syncs.
  public var externalSessionIndexDirectory: URL {
    local.appendingPathComponent(Self.externalSessionsFolderName, isDirectory: true)
  }

  /// The folder of the transcript search index of a client app (D207, Q66):
  /// the `client` folder of `session-search` in ``local``. The Mac app keeps
  /// there the index of the transcripts of other agents that it showed.
  public var clientSessionSearchDirectory: URL {
    sessionSearchDirectory.appendingPathComponent(
      Self.clientSessionSearchFolderName, isDirectory: true)
  }

  /// The folder of the transcript search indexes in ``local``: `session-search`.
  private var sessionSearchDirectory: URL {
    local.appendingPathComponent(Self.sessionSearchFolderName, isDirectory: true)
  }

  // MARK: - Presets

  /// The home of a host that gives its own two roots. Each folder of the
  /// home is in one of them, and the home reads no environment variable
  /// and no folder of the user's home directory.
  ///
  /// - Parameters:
  ///   - synced: The root of the data that follows the user.
  ///   - local: The root of the state of this machine.
  ///   - projects: The projects folder (``projectsDirectory``). It can be
  ///     outside `synced`, for example a folder of an iCloud container that
  ///     the Files app does not show.
  /// - Returns: The home.
  public static func makeCustom(synced: URL, local: URL, projects: URL) -> AgentHome {
    AgentHome(
      synced: synced,
      local: local,
      projectsDirectory: projects,
      hooksDirectory: local.appendingPathComponent(hooksFolderName, isDirectory: true),
      skillsMarketplaceCacheDirectory: local.appendingPathComponent(
        skillsMarketplaceFolderName, isDirectory: true),
      modelCacheDirectory: local.appendingPathComponent(modelsFolderName, isDirectory: true),
      routerCacheDirectory: local.appendingPathComponent(routerFolderName, isDirectory: true),
      languageServerInstallRecordDirectory: local.appendingPathComponent(
        languageServersFolderName, isDirectory: true),
      settingsLayout: .rooted)
  }

  /// The XDG home of the `acp-agent` CLI, with the folders that the CLI
  /// always used:
  ///
  /// - ``synced`` is `$XDG_CONFIG_HOME/<name>/`, and the user layer of each
  ///   settings stack is `$XDG_CONFIG_HOME/<dotfolder>/`.
  /// - ``local`` is `$XDG_DATA_HOME/<name>/`, and the hooks are in its
  ///   `hooks` folder.
  /// - ``projectsDirectory`` is the `projects` folder of ``synced``.
  /// - The caches stay the shared caches of the environment: the skills
  ///   marketplace cache of `MarketplaceStore.cacheDirectory(environment:)`
  ///   (`SKILLS_MARKETPLACE_CACHE`, or its default folder), and the Hugging
  ///   Face hub cache of ``SystemModelResolver/hubCacheDirectory(environment:modelCacheDirectory:)``.
  ///
  /// An XDG variable that is not an absolute path is not valid in the XDG
  /// Base Directory specification, thus it gives the default folder under
  /// the home directory.
  ///
  /// - Parameters:
  ///   - name: The dotfolder name of the host.
  ///   - environment: The environment that the XDG variables and the cache
  ///     variables are read from.
  /// - Returns: The home.
  public static func makeXDG(name: DotfolderName, environment: [String: String]) -> AgentHome {
    let configHome = baseDirectory(
      environment: environment, key: configHomeEnvironmentKey, defaultPath: defaultConfigHomePath)
    let local = baseDirectory(
      environment: environment, key: dataHomeEnvironmentKey, defaultPath: defaultDataHomePath
    ).appendingPathComponent(name.rawValue, isDirectory: true)
    let synced = configHome.appendingPathComponent(name.rawValue, isDirectory: true)
    return AgentHome(
      synced: synced,
      local: local,
      projectsDirectory: synced.appendingPathComponent(projectsFolderName, isDirectory: true),
      hooksDirectory: local.appendingPathComponent(hooksFolderName, isDirectory: true),
      skillsMarketplaceCacheDirectory: MarketplaceStore.cacheDirectory(environment: environment),
      modelCacheDirectory: SystemModelResolver.hubCacheDirectory(environment: environment),
      routerCacheDirectory: nil,
      languageServerInstallRecordDirectory: LspAutoInstall.defaultFailureRecordDirectory,
      settingsLayout: .xdg(configHome: configHome))
  }

  // MARK: - Derived folders

  /// The folder of the machine state of each project: `<local>/projects/`. It holds one
  /// ``projectStateDirectory(of:)`` for each project.
  var projectStatesDirectory: URL {
    local.appendingPathComponent(Self.projectsFolderName, isDirectory: true)
  }

  /// The folder of the machine state of one project:
  /// `<local>/projects/<key>/`, where the key is ``projectKey(of:)`` of
  /// `workingDirectory`.
  ///
  /// The state of a project that belongs to this machine goes here, and
  /// never into the project folder, because the project folder can be in
  /// ``synced``: the index of the code context, a live SQLite database, in
  /// ``codeContextIndexDirectory(of:)``, and the store of the shell in
  /// ``shellStoreDirectory(of:)``.
  ///
  /// - Parameter workingDirectory: The working directory of the project.
  /// - Returns: The folder. The call does not make it.
  public func projectStateDirectory(of workingDirectory: URL) -> URL {
    projectStatesDirectory
      .appendingPathComponent(Self.projectKey(of: workingDirectory), isDirectory: true)
  }

  /// The name of the folder of the large tool outputs in the state folder of a project.
  static let toolOutputFolderName = "tool-output"

  /// The folder of one session for the large outputs of its tools:
  /// `<local>/projects/<key>/tool-output/<session ULID>/`, in the
  /// ``projectStateDirectory(of:)`` of the working directory of the session.
  ///
  /// The folder is not in the recording root. That root is in the project folder by default,
  /// and the project folder can be in git or in ``synced``. The tools of the session make the
  /// folder with mode `0700` and write each file with mode `0600`
  /// (`ToolContext.toolOutputFolder` of FoundationModelsExtras). The delete of the session removes
  /// the folder (``RoutedACPAgent/deleteHostFiles(of:)``).
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - session: The id of the session. A child session has its own folder.
  /// - Returns: The folder. The call does not make it.
  public func toolOutputDirectory(of workingDirectory: URL, session: ULID) -> URL {
    projectStateDirectory(of: workingDirectory)
      .appendingPathComponent(Self.toolOutputFolderName, isDirectory: true)
      .appendingPathComponent(session.ulidString, isDirectory: true)
  }

  /// The function that the router calls for each session that it makes, forks or restores
  /// (`Router.ToolOutputFolder`): it gives ``toolOutputDirectory(of:session:)``.
  public var toolOutputFolder: Router.ToolOutputFolder {
    { session, workingDirectory in
      toolOutputDirectory(of: workingDirectory, session: session)
    }
  }

  /// The index folder of the code context of one project: the
  /// `code-context` folder of its ``projectStateDirectory(of:)``. The code
  /// context keeps its database (`kit.db`) there, and never in the project
  /// folder, which can be in ``synced``. The sessions of one project share
  /// one code context, thus one index.
  ///
  /// - Parameter workingDirectory: The root of the code context.
  /// - Returns: The folder. The call does not make it.
  public func codeContextIndexDirectory(of workingDirectory: URL) -> URL {
    projectStateDirectory(of: workingDirectory)
      .appendingPathComponent(Self.codeContextFolderName, isDirectory: true)
  }

  /// The default shell store of one project: the `shell` folder of its
  /// ``projectStateDirectory(of:)``. The shell capability keeps the history
  /// and the captured output of the commands there, unless
  /// `tools.shell.storeDirectory` names an other folder.
  ///
  /// - Parameter workingDirectory: The working directory of the project.
  /// - Returns: The folder. The call does not make it.
  public func shellStoreDirectory(of workingDirectory: URL) -> URL {
    projectStateDirectory(of: workingDirectory)
      .appendingPathComponent(Self.shellFolderName, isDirectory: true)
  }

  /// The user layer root of a settings stack.
  ///
  /// - Parameters:
  ///   - dotfolder: The dotfolder name of the stack: the folder of the
  ///     stack in the XDG configuration home.
  ///   - folderInRoot: The folder of the stack in ``synced`` with the
  ///     rooted layout, or `nil` for ``synced`` itself.
  /// - Returns: The folder.
  func userLayerRoot(dotfolder: String, folderInRoot: String?) -> URL {
    switch settingsLayout {
    case .xdg(let configHome):
      return configHome.appendingPathComponent(dotfolder, isDirectory: true)
    case .rooted:
      guard let folderInRoot else {
        return synced
      }
      return synced.appendingPathComponent(folderInRoot, isDirectory: true)
    }
  }

  // MARK: - Helpers

  /// The key of one project: the lowercase hexadecimal SHA-256 of the
  /// standardized path of its working directory, with the symbolic links
  /// resolved. Thus `/a/b/../c`, `/a/c/` and a link to `/a/c` give one key.
  ///
  /// The key names the machine state of the project
  /// (``projectStateDirectory(of:)``), and it is the hook session key of
  /// each session of the agent in that working directory
  /// (``HookLineage/init(workingDirectory:origin:)``), so the sessions of one
  /// folder share one snapshot timeline. The path is the one that the code
  /// context keys its roots by and that Router compares the folders of a
  /// fork by.
  ///
  /// - Parameter workingDirectory: The working directory of the project.
  /// - Returns: The key, one safe path component.
  static func projectKey(of workingDirectory: URL) -> String {
    SHA256.hash(
      data: Data(workingDirectory.standardizedFileURL.resolvingSymlinksInPath().path.utf8)
    )
    .map { String(format: digestByteFormat, $0) }
    .joined()
  }

  /// One XDG base directory: the absolute folder that `key` of
  /// `environment` names, or `defaultPath` under the home directory.
  ///
  /// - Parameters:
  ///   - environment: The environment to read.
  ///   - key: The XDG variable.
  ///   - defaultPath: The default folder, relative to the home directory.
  /// - Returns: The folder.
  private static func baseDirectory(
    environment: [String: String], key: String, defaultPath: String
  ) -> URL {
    guard let path = environment[key], path.hasPrefix("/") else {
      return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(defaultPath, isDirectory: true)
    }
    return URL(fileURLWithPath: path, isDirectory: true)
  }
}
