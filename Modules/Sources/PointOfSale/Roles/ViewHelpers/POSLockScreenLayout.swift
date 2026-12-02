import Foundation

struct POSLockScreenLayout {
    let keySize: CGFloat
    let verticalPadding: CGFloat
    let sectionSpacing: CGFloat
    let showsIllustration: Bool

    /// Compact height keeps one centered column with the title on top and no illustration, so the keypad stays as large as possible.
    init(viewportSize: CGSize, preferredKeySize: CGFloat, titleHeight: CGFloat, illustrationHeight: CGFloat,
         statusHeight: CGFloat, footerHeight: CGFloat = 0, isCompactHeight: Bool, metrics: POSMetrics) {
        let keypadWidth = viewportSize.width - metrics.padding.xxLarge * 2
        let compactPadding = footerHeight > 0 ? metrics.padding.xSmall : metrics.padding.small
        let normalPadding = isCompactHeight ? compactPadding : metrics.padding.xxLarge
        let reducedPadding = isCompactHeight ? compactPadding : metrics.padding.medium
        let compactSpacing = footerHeight > 0 ? metrics.spacing.small : metrics.spacing.medium
        let sectionSpacing = isCompactHeight ? compactSpacing : metrics.spacing.xLarge
        let footerSpace = footerHeight > 0 ? footerHeight + sectionSpacing : 0
        let illustratedHeaderHeight = titleHeight + illustrationHeight + metrics.spacing.xLarge

        func contentHeight(keySize: CGFloat, headerHeight: CGFloat) -> CGFloat {
            let keypad = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: keySize, metrics: metrics)
            return headerHeight + sectionSpacing + statusHeight + metrics.spacing.xLarge + keypad.height + footerSpace
        }

        let preferredHeaderHeight = isCompactHeight ? titleHeight : illustratedHeaderHeight
        let preferredHeight = contentHeight(keySize: preferredKeySize, headerHeight: preferredHeaderHeight)
        verticalPadding = preferredHeight + normalPadding * 2 <= viewportSize.height ? normalPadding : reducedPadding
        let availableHeight = viewportSize.height - verticalPadding * 2

        func fittedKeySize(headerHeight: CGFloat) -> CGFloat {
            POSPINEntryViewHelper.lockScreenKeySize(
                fitting: CGSize(width: keypadWidth,
                                height: availableHeight - headerHeight - sectionSpacing - statusHeight - metrics.spacing.xLarge - footerSpace),
                preferred: preferredKeySize, metrics: metrics
            )
        }

        let illustratedKeySize = fittedKeySize(headerHeight: illustratedHeaderHeight)
        showsIllustration = !isCompactHeight
            && contentHeight(keySize: illustratedKeySize, headerHeight: illustratedHeaderHeight) <= availableHeight
        keySize = showsIllustration ? illustratedKeySize : fittedKeySize(headerHeight: titleHeight)
        self.sectionSpacing = sectionSpacing
    }
}
