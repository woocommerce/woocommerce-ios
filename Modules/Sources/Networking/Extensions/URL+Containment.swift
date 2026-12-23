import Foundation

extension URL {
    /// Returns true when this file URL is strictly inside `directory`.
    /// Both paths are standardized and compared by component, so `tmp-other` is not inside `tmp`.
    func isContained(in directory: URL) -> Bool {
        let directoryComponents = directory.standardizedFileURL.pathComponents
        let components = standardizedFileURL.pathComponents
        return components.count > directoryComponents.count && components.starts(with: directoryComponents)
    }
}
