import Foundation

/// A defaults suite name inside the temporary directory. Removing a named suite still leaves an empty
/// plist behind, so a plain name adds one file to `~/Library/Preferences` per test, forever.
func temporaryDefaultsName(_ label: String) -> String {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("WaddlyTests.\(label).\(UUID().uuidString)").path
}
