// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import SPFKBase

/// Resolves an output directory by appending subdirectories derived from tag values.
///
/// Given an ordered list of string keys, each key is looked up in a `[String: String]`
/// tags dictionary. Non-empty values are split on `"/"` to support nested folder paths
/// (e.g. `"Music/Classical"` → `Music/Classical/`), sanitized, and appended in order
/// to the base directory.
public struct GroupByTagDirectory {
    public let keys: [String]

    /// Whether a `"/"` in a value nests a folder. When `false` it becomes `"-"`, for values such as a lens's `f/1.8`.
    public let nestsOnSlash: Bool

    /// Creates a resolver with an ordered list of tag keys.
    /// An empty keys list always returns `base` unchanged.
    public init(_ keys: [String] = [], nestsOnSlash: Bool = true) {
        self.keys = keys
        self.nestsOnSlash = nestsOnSlash
    }

    /// Resolves the output directory, appending subdirectories from each key's tag value.
    ///
    /// Keys with missing or blank values are skipped, as are components made only of dots. Each value
    /// is split on `"/"` to support nested folder paths, unless ``nestsOnSlash`` is `false`.
    public func resolve(base: URL, tags: [String: String]) -> URL {
        var result = base
        for key in keys {
            guard
                let value = tags[key],
                !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }

            let segments = nestsOnSlash
                ? value.components(separatedBy: "/")
                : [value.replacingOccurrences(of: "/", with: "-")]

            let components = segments
                .map(Self.sanitized)
                .filter { !$0.isEmpty && !$0.allSatisfy { $0 == "." } }

            result = components.reduce(result) {
                $0.appending(component: $1, directoryHint: .isDirectory)
            }
        }
        return result
    }
}

// MARK: - Path Sanitization

extension GroupByTagDirectory {
    /// `component` as a folder name: trims whitespace and leading dots (which hide a folder),
    /// replaces `:` (which macOS Finder treats as `/`) with `-`, and shortens to the 255-byte file
    /// name limit on whole characters. Never changes case.
    public static func sanitized(_ component: String) -> String {
        let sanitized = String(component.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "." })
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "-")

        var byteCount = 0
        let kept = sanitized.prefix {
            byteCount += $0.utf8.count
            return byteCount <= 255
        }
        return String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
