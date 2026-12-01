import FoundationModelsACPAgent
import FoundationModelsRouter

/// The profile of a test that builds its configuration in code, with no
/// profile file and no load.
///
/// The agent has no compiled profile and Router has no default standard
/// model (D226): `AgentConfiguration()` has no profile, and an agent over it
/// does not start. A test that needs a profile, and reads no file, starts
/// from ``configuration``, whose profile names one standard model of its
/// own. The stub router loads any model, so the model downloads nothing.
public enum StubProfileConfiguration {
  /// The one standard model of the profile, with its MTP drafter. The
  /// `flash` slot names it too.
  public static let standardModel = ModelRef(
    repo: "mlx-community/Qwen3.5-9B-4bit", drafter: "mlx-community/Qwen3.5-9B-MTP-4bit")

  /// The profile: ``standardModel`` under the name of the default profile,
  /// and the defaults of Router for each other slot.
  public static var definition: ProfileDefinition {
    ProfileDefinition(name: DefaultProfiles.defaultName, standard: [standardModel])
  }

  /// The in-code defaults of the configuration with ``definition`` as its
  /// profile.
  public static var configuration: AgentConfiguration {
    var configuration = AgentConfiguration()
    configuration.profile = ProfileConfiguration(definition: definition)
    return configuration
  }
}
