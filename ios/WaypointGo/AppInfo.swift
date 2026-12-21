// Which Waypoint Go this is: the same release number as Waypoint on the Mac, and when it was built.

import Foundation

enum AppInfo {
    /// The release, e.g. "1.8" (build-ipa.sh copies it from version.txt).
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// When this copy was built, if it came from GitHub.
    static var built: Date? {
        UpdateCheck.built > 0 ? Date(timeIntervalSince1970: UpdateCheck.built) : nil
    }

    /// "1.8 · Dec 21, 5:46 AM"
    static var summary: String {
        built.map { "\(version) · \($0.formatted(date: .abbreviated, time: .shortened))" } ?? version
    }
}
