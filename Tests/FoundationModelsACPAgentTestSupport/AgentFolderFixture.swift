import Foundation

/// The one writer of an agent folder of a test: the folder named by the agent id, and its
/// `AGENT.md` with the id and a description. The unit target and the integration package both
/// call it, so no suite keeps its own copy of the file format.
public enum AgentFolderFixture {
  /// The name of the document file inside an agent folder.
  public static let documentName = "AGENT.md"

  /// The path of the project layer that holds agent folders, relative to a project folder.
  static let projectLayerPath = ".agents/agents"

  /// The body of an agent document when the test gives no body.
  public static let defaultBody = "Do the task."

  /// The `name` key of the sample agent of a folder. The name has capitals and a space, so its
  /// default session name is different from the name.
  public static let sampleAgentName = "Travel Planner"

  /// The default session name that ``sampleAgentName`` gives.
  public static let sampleAgentSlug = "travel-planner"

  /// The text of one agent document: a frontmatter with the name, the description and the extra
  /// keys, then a body.
  ///
  /// - Parameters:
  ///   - id: The agent id, which is the `name` field.
  ///   - description: The `description` field.
  ///   - extraKeys: Further frontmatter lines, each one `key: value`, in order. Empty by default.
  ///   - body: The body of the agent. ``defaultBody`` by default.
  /// - Returns: The document text.
  public static func document(
    id: String, description: String, extraKeys: [String] = [], body: String = defaultBody
  ) -> String {
    let extraLines = extraKeys.map { "\($0)\n" }.joined()
    return "---\nname: \(id)\ndescription: \(description)\n\(extraLines)---\n\n\(body)\n"
  }

  /// Writes the root `AGENT.md` of `folder`, with the `name` key `name` and the description
  /// `The <name> test agent.`.
  ///
  /// - Parameters:
  ///   - name: The `name` key of the document.
  ///   - folder: The folder of the document, for example the working directory of a session.
  /// - Throws: The directory-creation or write error.
  public static func writeAgent(named name: String, in folder: URL) throws {
    try writeDocument(document(id: name, description: "The \(name) test agent."), in: folder)
  }

  /// Writes `text` as the `AGENT.md` of `folder`, and creates the folder first. Each writer of an
  /// `AGENT.md` in the tests calls it, so the file is written the same way in each suite.
  ///
  /// - Parameters:
  ///   - text: The document text.
  ///   - folder: The folder of the document.
  /// - Throws: The directory-creation or write error.
  public static func writeDocument(_ text: String, in folder: URL) throws {
    try TestFileFixture.write(text, named: documentName, in: folder)
  }

  /// The agent folder `<project>/.agents/agents/<id>` of a project agent.
  ///
  /// - Parameters:
  ///   - id: The agent id, which is the folder name.
  ///   - project: The project folder, or the working directory of the session.
  /// - Returns: The URL of the agent folder.
  public static func projectAgentFolder(id: String, in project: URL) -> URL {
    projectLayer(of: project).appendingPathComponent(id, isDirectory: true)
  }

  /// The project layer `<project>/.agents/agents` that holds the agent folders.
  ///
  /// - Parameter project: The project folder, or the working directory of the session.
  /// - Returns: The URL of the layer.
  static func projectLayer(of project: URL) -> URL {
    project.appendingPathComponent(projectLayerPath, isDirectory: true)
  }

  /// Writes the agent folder `<layer>/<id>/AGENT.md`.
  ///
  /// - Parameters:
  ///   - id: The agent id, which is the folder name and the `name` field.
  ///   - layer: The folder that holds the agent folder.
  ///   - description: The `description` field.
  ///   - extraKeys: Further frontmatter lines, each one `key: value`. Empty by default.
  ///   - body: The body of the agent. ``defaultBody`` by default.
  /// - Throws: The directory-creation or write error.
  public static func write(
    id: String, under layer: URL, description: String, extraKeys: [String] = [],
    body: String = defaultBody
  ) throws {
    try writeDocument(
      document(id: id, description: description, extraKeys: extraKeys, body: body),
      in: layer.appendingPathComponent(id, isDirectory: true))
  }

  /// Writes the agent folder `<project>/.agents/agents/<id>/AGENT.md`.
  ///
  /// - Parameters:
  ///   - id: The agent id, which is the folder name and the `name` field.
  ///   - project: The project folder, or the working directory of the session.
  ///   - description: The `description` field. Defaults to `The <id> test agent.`.
  ///   - extraKeys: Further frontmatter lines, each one `key: value`. Empty by default.
  ///   - body: The body of the agent. ``defaultBody`` by default.
  /// - Throws: The directory-creation or write error.
  public static func writeProjectAgent(
    id: String, in project: URL, description: String? = nil, extraKeys: [String] = [],
    body: String = defaultBody
  ) throws {
    try write(
      id: id, under: projectLayer(of: project),
      description: description ?? "The \(id) test agent.", extraKeys: extraKeys, body: body)
  }
}
