import SwiftUI

/// Dynamic Type limits shared by the module's chrome components.
public enum StoreDynamicTypeScaling {
    /// Where bars and fields stop growing (``StoreTopAppBar``, ``StoreSearchField``), so they
    /// stay in step on one screen. Content below them keeps scaling.
    public static let chromeMaximum: DynamicTypeSize = .accessibility2
}
