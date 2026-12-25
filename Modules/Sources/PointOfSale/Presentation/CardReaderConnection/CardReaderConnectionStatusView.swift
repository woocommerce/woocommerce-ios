import SwiftUI

struct CardReaderConnectionStatusView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posBackgroundAppearance) var backgroundAppearance
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @ScaledMetric private var scale: CGFloat = 1.0
    @Environment(\.isEnabled) var isEnabled
    @State private var isCancellingReconnection = false

    @ViewBuilder
    private func circleIcon(with color: Color) -> some View {
        Image(systemName: "circle.fill")
            .resizable()
            .frame(width: Constants.imageDimension * min(scale, 1.5), height: Constants.imageDimension * min(scale, 1.5))
            .foregroundColor(color)
            .accessibilityHidden(true)
    }

    var body: some View {
        Group {
            switch posModel.cardReaderConnectionStatus {
            case .connected:
                POSMenu {
                    POSMenuButton {
                        posModel.disconnectCardReader()
                    } label: {
                        Text(Localization.disconnectCardReader)
                    }
                } label: {
                    HStack(spacing: metrics.spacing.medium) {
                        circleIcon(with: Color.posSuccess)
                        Text(Localization.readerConnected)
                            .foregroundColor(connectedFontColor)
                    }
                    .padding(.horizontal, metrics.padding.large)
                    .frame(maxHeight: .infinity)
                }
                .accessibilityLabel(Localization.readerConnected)
                .accessibilityIdentifier("pos-reader-connected")
            case .disconnecting:
                progressIndicatingCardReaderStatus(title: Localization.readerDisconnecting)
            case .cancellingConnection:
                progressIndicatingCardReaderStatus(title: Localization.pleaseWait)
            case .disconnected:
                Button {
                    posModel.connectCardReader()
                } label: {
                    HStack(spacing: metrics.spacing.medium) {
                        circleIcon(with: Color.posAlert)
                        Text(Localization.readerDisconnected)
                            .foregroundColor(disconnectedFontColor)
                    }
                    .padding(.horizontal, metrics.spacing.medium)
                    .frame(maxHeight: .infinity)
                    .overlay(
                        RoundedRectangle(cornerRadius: Constants.disconnectedBorderCornerRadius)
                            .stroke(disconnectedBorderColor, lineWidth: Constants.disconnectedBorderWidth)
                    )
                    .padding(metrics.spacing.small)
                }
                .accessibilityIdentifier("pos-connect-reader-button")
            case .reconnecting:
                POSMenu {
                    POSMenuButton {
                        isCancellingReconnection = true
                        posModel.cancelReconnection()
                    } label: {
                        Text(Localization.cancelReconnection)
                    }
                } label: {
                    progressIndicatingCardReaderStatus(
                        title: isCancellingReconnection ? Localization.cancellingReconnection : Localization.readerReconnecting
                    )
                }
                .accessibilityLabel(isCancellingReconnection ? Localization.cancellingReconnection : Localization.readerReconnecting)
                .disabled(isCancellingReconnection)
                .accessibilityIdentifier("pos-reader-reconnecting")
            }
        }
        .font(Constants.font)
        .onChange(of: posModel.cardReaderConnectionStatus) {
            isCancellingReconnection = false
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

private extension CardReaderConnectionStatusView {
    @ViewBuilder
    func progressIndicatingCardReaderStatus(title: String) -> some View {
        HStack(spacing: metrics.spacing.medium) {
            ProgressView()
                .progressViewStyle(POSProgressViewStyle(
                    size: Constants.progressIndicatorDimension * scale,
                    lineWidth: Constants.progressIndicatorLineWidth * scale
                ))
            Text(title)
                .foregroundColor(connectedFontColor)
        }
        .padding(.horizontal, metrics.padding.large)
        .frame(maxHeight: .infinity)
    }
}

private extension CardReaderConnectionStatusView {
    var connectedFontColor: Color {
        switch backgroundAppearance {
        case .primary:
            .posOnSurface
        case .secondary:
            POSFloatingControlView.secondaryFontColor
        }
    }

    var disconnectedFontColor: Color {
        switch backgroundAppearance {
        case .primary:
            .posOnSurface
        case .secondary:
            POSFloatingControlView.secondaryFontColor
        }
    }

    var disconnectedBorderColor: Color {
        switch backgroundAppearance {
        case .primary:
            .posPrimary
        case .secondary:
            POSFloatingControlView.secondaryFontColor
        }
    }
}

private extension CardReaderConnectionStatusView {
    enum Constants {
        static let imageDimension: CGFloat = 14
        static let progressIndicatorDimension: CGFloat = 10
        static let progressIndicatorLineWidth: CGFloat = 2
        static let font = POSFontStyle.posBodyMediumRegular()
        static let disconnectedBorderCornerRadius: CGFloat = POSCornerRadiusStyle.small.value
        static let disconnectedBorderWidth: CGFloat = 2
    }
}

private extension CardReaderConnectionStatusView {
    enum Localization {
        static let readerConnected = NSLocalizedString(
            "pointOfSale.floatingButtons.readerConnected.title",
            value: "Reader connected",
            comment: "The title of the floating button to indicate that reader is connected."
        )

        static let readerDisconnected = NSLocalizedString(
            "pointOfSale.floatingButtons.readerDisconnected.title",
            value: "Connect your reader",
            comment: "The title of the floating button to indicate that reader is disconnected and prompt connect after tapping."
        )

        static let readerDisconnecting = NSLocalizedString(
            "pointOfSale.floatingButtons.readerDisconnecting.title",
            value: "Disconnecting",
            comment: "The title of the floating button to indicate that reader is in the process " +
            " of disconnecting."
        )

        static let disconnectCardReader = NSLocalizedString(
            "pointOfSale.floatingButtons.disconnectCardReader.button.title.2",
            value: "Disconnect reader",
            comment: "The title of the menu button to disconnect a connected card reader, as confirmation."
        )

        static let pleaseWait = NSLocalizedString(
            "pointOfSale.floatingButtons.cancellingConnection.pleaseWait.title",
            value: "Please wait",
            comment: "The title of the floating button to indicate that the reader is not ready for another " +
            "connection, usually because a connection has just been cancelled"
        )

        static let readerReconnecting = NSLocalizedString(
            "pointOfSale.floatingButtons.readerReconnecting.title",
            value: "Reconnecting…",
            comment: "The title of the floating button to indicate that the reader is attempting to reconnect."
        )

        static let cancelReconnection = NSLocalizedString(
            "pointOfSale.floatingButtons.cancelReconnection.button.title",
            value: "Cancel reconnection",
            comment: "The title of the menu button to cancel an ongoing card reader reconnection attempt."
        )

        static let cancellingReconnection = NSLocalizedString(
            "pointOfSale.floatingButtons.cancellingReconnection.title",
            value: "Cancelling…",
            comment: "The title of the floating button to indicate that the reader reconnection is being cancelled."
        )
    }
}

#if DEBUG

#Preview {
    VStack(spacing: POSMetrics.regular.spacing.none) {
        CardReaderConnectionStatusView()
            .background(Color.posSurfaceContainerLow)
            .frame(height: 80) // swiftlint:disable:this pos_hardcoded_frame_size
            .environment(POSPreviewHelpers.makePreviewAggregateModel())
    }
}

#endif
