import Foundation

/// Where the app keeps its files. Freefall uses the usual places in the home
/// folder; LunaMoth sets `root` at launch to a data folder of its own (in the
/// checkout), so logs, history, settings and models stay there.
public enum AppHome {
    public static var root: URL?

    /// ~/Library/Application Support/Freefall
    public static var support: URL {
        root?.appendingPathComponent("support")
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Freefall")
    }

    /// ~/Library/Logs/Freefall
    public static var logs: URL {
        root?.appendingPathComponent("logs")
            ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Freefall")
    }

    /// ~/.freefall (the brain's data_dir)
    public static var data: URL {
        root?.appendingPathComponent("data") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".freefall")
    }

    /// On-device speech models (the brain's FREEFALL_MODELS_DIR).
    public static var models: URL { support.appendingPathComponent("models") }

    /// What the brain needs to use the same places (empty when root is nil).
    public static var brainEnvironment: [String: String] {
        guard root != nil else { return [:] }
        return ["FREEFALL_DATA_DIR": data.path, "FREEFALL_MODELS_DIR": models.path]
    }
}
