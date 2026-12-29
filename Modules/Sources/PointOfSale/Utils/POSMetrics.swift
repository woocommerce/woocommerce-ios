import SwiftUI

struct POSMetrics: Equatable {
    struct Scale: Equatable {
        let none: CGFloat
        let xSmall: CGFloat
        let small: CGFloat
        let medium: CGFloat
        let large: CGFloat
        let xLarge: CGFloat
        let xxLarge: CGFloat
    }

    struct StatusIconSize: Equatable {
        let fullScreen: CGFloat
        let dialog: CGFloat
    }

    let spacing: Scale
    let padding: Scale
    let statusIconSize: StatusIconSize
    let productCardSize: CGFloat
    let cartRowSize: CGFloat
    let checkboxSize: CGFloat
    let setupIconSize: CGFloat
    let pinKeySize: CGFloat
    let rowImageSize: CGFloat

    var menuRowMinHeight: CGFloat {
        self == .compact ? 48 : 64
    }

    /// Illustration size on empty and error screens, matching Android POS (80pt, scaled to 75% on phones).
    var statusIllustrationSize: CGFloat {
        self == .compact ? 60 : 80
    }

    /// Smaller on a landscape phone, where there's little height.
    func onboardingGuideIllustrationHeight(isVerticallyCompact: Bool) -> CGFloat {
        if isVerticallyCompact {
            return 64
        }
        return self == .compact ? 120 : 154
    }

    func onboardingGuideVideoThumbnailHeight(availableHeight: CGFloat, isVerticallyCompact: Bool) -> CGFloat {
        min(max(availableHeight, isVerticallyCompact ? 64 : 96), self == .compact ? 190 : 244)
    }

    /// Before Dynamic Type scaling. As in the design, it keeps the guide's titles in line across steps.
    static let onboardingGuideTextMinHeight: CGFloat = 144

    static let minimumTapTargetSize: CGFloat = 44

    static let totalsMinWidth: CGFloat = 382

    /// Fits the default `POSProgressViewStyle` ring, whose stroke extends past its own frame.
    static let loadingIndicatorSize: CGFloat = 160

    static let regular = POSMetrics(spacing: .regular,
                                    padding: .regular,
                                    statusIconSize: .regular,
                                    productCardSize: 112,
                                    cartRowSize: 96,
                                    checkboxSize: 32,
                                    setupIconSize: 112,
                                    pinKeySize: 90,
                                    rowImageSize: 56)
    static let compact = POSMetrics(spacing: .compact,
                                    padding: .compact,
                                    statusIconSize: .compact,
                                    productCardSize: 96,
                                    cartRowSize: 80,
                                    checkboxSize: 24,
                                    setupIconSize: 84,
                                    pinKeySize: 72,
                                    rowImageSize: 52)

    func modalCardPadding(isCompactWidth: Bool) -> CGFloat {
        isCompactWidth ? padding.medium : padding.xLarge
    }

    static func metrics(for layoutScale: POSLayoutScale) -> POSMetrics {
        switch layoutScale {
        case .regular:
            .regular
        case .compact:
            .compact
        }
    }
}

extension POSMetrics.Scale {
    static let regular = POSMetrics.Scale(none: 0, xSmall: 4, small: 8, medium: 16, large: 24, xLarge: 32, xxLarge: 40)
    static let compact = POSMetrics.Scale(none: 0, xSmall: 4, small: 8, medium: 12, large: 16, xLarge: 20, xxLarge: 24)
}

extension POSMetrics.StatusIconSize {
    static let regular = POSMetrics.StatusIconSize(fullScreen: 160, dialog: 80)
    static let compact = POSMetrics.StatusIconSize(fullScreen: 120, dialog: 60)
}

extension EnvironmentValues {
    var posMetrics: POSMetrics {
        POSMetrics.metrics(for: posLayoutScale)
    }
}

private struct POSPaddingModifier: ViewModifier {
    @Environment(\.posMetrics) private var metrics

    let edges: Edge.Set
    let token: KeyPath<POSMetrics.Scale, CGFloat>

    func body(content: Content) -> some View {
        content.padding(edges, metrics.padding[keyPath: token])
    }
}

extension View {
    func posPadding(_ token: KeyPath<POSMetrics.Scale, CGFloat>) -> some View {
        posPadding(.all, token)
    }

    func posPadding(_ edges: Edge.Set, _ token: KeyPath<POSMetrics.Scale, CGFloat>) -> some View {
        modifier(POSPaddingModifier(edges: edges, token: token))
    }
}
