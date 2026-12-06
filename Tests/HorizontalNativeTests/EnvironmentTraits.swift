import Foundation
import Testing

/// What a test reads from the environment, read the same way by the trait
/// that decides whether the test runs and by the test itself.
enum TestEnvironment {
    /// The variable's value, or nil when it is unset or empty.
    static func string(_ name: String) -> String? {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else { return nil }
        return value
    }

    /// A comma-separated list of counts ("400,800"), empty when unset.
    static func counts(_ name: String) -> [Int] {
        string(name)?.split(separator: ",").compactMap { Int($0) } ?? []
    }

    /// `HORIZONTAL_REAL_BOARD_FOLDER`, when it is a project folder with a
    /// board in it.
    static var realBoardFolder: URL? {
        guard let path = string("HORIZONTAL_REAL_BOARD_FOLDER") else { return nil }
        let folder = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("board.json").path) ? folder : nil
    }

    /// `HORIZONTAL_GOLDEN_BOARD`, when the file it names is there.
    static var goldenBoardPath: String? {
        guard let path = string("HORIZONTAL_GOLDEN_BOARD"), FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }
}

extension Trait where Self == ConditionTrait {
    /// Runs the test only on a machine with a real board to read.
    static var requiresRealBoard: Self {
        .enabled(if: TestEnvironment.realBoardFolder != nil,
                 "set HORIZONTAL_REAL_BOARD_FOLDER to a real board's project folder to run")
    }

    /// Runs the test only on a machine with the golden board to read.
    static var requiresGoldenBoard: Self {
        .enabled(if: TestEnvironment.goldenBoardPath != nil,
                 "set HORIZONTAL_GOLDEN_BOARD to a real board's project file to run")
    }

    /// Runs the test only on a machine with a horizon-pool checkout at
    /// ~/Repositories/horizon-pool.
    static var requiresStockPool: Self {
        .enabled(if: FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Repositories/horizon-pool/pool.json"),
                 "horizon-pool checkout not available")
    }

    /// Runs a test that reaches outside the machine only when asked to.
    static var requiresNetwork: Self {
        .enabled(if: TestEnvironment.string("HORIZONTAL_NETWORK_TESTS") == "1", "set HORIZONTAL_NETWORK_TESTS=1")
    }

    /// Runs the test only when `name` is set to something.
    static func requiresEnvironment(_ name: String, _ comment: Comment) -> Self {
        .enabled(if: TestEnvironment.string(name) != nil, comment)
    }

    /// Runs a timing test only when `name` lists the counts to time.
    static func requiresCounts(_ name: String, _ comment: Comment) -> Self {
        .enabled(if: !TestEnvironment.counts(name).isEmpty, comment)
    }
}
