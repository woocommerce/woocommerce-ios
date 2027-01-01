import SwiftUI
import struct WooFoundation.SafariView

struct POSSettingsHardwareDetailView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posExternalViews) private var externalViews
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor

    let settingsController: POSSettingsControllerProtocol

    @Binding var navigationPath: NavigationPath
    @State private var showSupport: Bool = false
    @State private var isCancellingReconnection: Bool = false

    /// Receipt printers appear in the hardware list only when the printer feature is enabled,
    /// which is signalled by the settings controller exposing a printer connection controller.
    private var hardwareDestinations: [HardwareDestination] {
        HardwareDestination.allCases.filter { destination in
            switch destination {
            case .printers:
                return settingsController.printerConnectionController != nil
            default:
                return true
            }
        }
    }

    var body: some View {
        @Bindable var posModel = posModel
        VStack(spacing: metrics.spacing.none) {
            POSPageHeaderView(title: Localization.hardwareTitle)
                .foregroundColor(.posSurface)

            VStack(spacing: metrics.spacing.small) {
                ForEach(hardwareDestinations) { destination in
                    NavigationLink(value: NavigationDestination.hardware(destination)) {
                        VStack(alignment: .leading, spacing: metrics.padding.xSmall) {
                            Text(destination.title)
                                .font(.posBodyLargeBold)
                                .foregroundStyle(Color.posOnSurface)
                                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            Text(destination.subtitle)
                                .font(.posBodyMediumRegular())
                                .foregroundStyle(.secondary)
                                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        }
                        .posPadding(\.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.posSurfaceContainerLowest)
                        .posItemCardBorderStyles()
                    }
                    .buttonStyle(.posPlain)
                    .accessibilityLabel("\(destination.title), \(destination.subtitle)")
                }
            }
            .posContentPadding(.horizontal, metrics.padding.medium)

            Spacer()
        }
        .background(backgroundColor)
        .navigationDestination(for: NavigationDestination.self) { destination in
            switch destination {
            case .hardware(.cardReaders):
                POSSettingsCardReadersDetailView(settingsController: settingsController,
                                                 navigationPath: $navigationPath,
                                                 isCancellingReconnection: $isCancellingReconnection)
                    .environment(\.posHeaderBackButtonConfiguration, nil)
            case .hardware(.scanners):
                POSSettingsScannersDetailView(navigationPath: $navigationPath)
                    .environment(\.posHeaderBackButtonConfiguration, nil)
            case .hardware(.printers):
                if let printerConnectionController = settingsController.printerConnectionController {
                    POSSettingsPrintersDetailView(controller: printerConnectionController, navigationPath: $navigationPath)
                        .environment(\.posHeaderBackButtonConfiguration, nil)
                }
            }
        }
        .onChange(of: posModel.cardReaderConnectionStatus) {
            isCancellingReconnection = false
        }
        .posModal(item: $posModel.cardPresentPaymentAlertViewModel, style: .cardReaderConnection, onDismiss: {
            posModel.cardPresentPaymentAlertViewModel?.onDismiss?()
        }, content: { alertType in
            PointOfSaleCardPresentPaymentAlert(alertType: alertType)
                .posInteractiveDismissDisabled(alertType.isDismissDisabled)
        })
        .posModal(item: $posModel.cardPresentPaymentOnboardingViewContainer, style: .cardPaymentsOnboarding, onDismiss: {
            posModel.cancelCardPaymentsOnboarding()
        }, content: { viewContainer in
            paymentsOnboardingView(from: viewContainer)
        })
        .posSheet(isPresented: $showSupport) {
            supportForm
                .interactiveDismissDisabled(true)
        }
    }
}

// MARK: - Views
private extension POSSettingsHardwareDetailView {
    func paymentsOnboardingView(from onboardingViewContainer: CardPresentPaymentOnboardingViewContainer) -> some View {
        onboardingViewContainer.configuration.showSupport = {
            posModel.cancelCardPaymentsOnboarding()
            showSupport = true
        }

        return PointOfSaleCardPresentPaymentOnboardingView(
            viewModel: .init(onboardingViewContainer: onboardingViewContainer,
                             onDismissTap: {
                                 posModel.cancelCardPaymentsOnboarding()
                             }))
        .onAppear {
            posModel.trackCardPaymentsOnboardingShown()
        }
    }

    var supportForm: some View {
        NavigationStack {
            externalViews.createSupportFormView(isPresented: $showSupport, sourceTag: Constants.supportTag)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Localization.supportCancel) {
                        showSupport = false
                    }
                }
            }
        }
    }
}

// MARK: - Card readers

private struct POSSettingsCardReadersDetailView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor

    let settingsController: POSSettingsControllerProtocol

    @Binding var navigationPath: NavigationPath
    @Binding var isCancellingReconnection: Bool
    @State private var showCardReaderDocumentationModal: Bool = false

    private var cardReaderName: String {
        settingsController.connectedCardReader?.name ?? Localization.cardReaderNotConnected
    }

    private var formattedBatteryLevel: String {
        guard let batteryLevel = settingsController.connectedCardReader?.batteryLevel else {
            return Localization.batteryLevelUnknown
        }
        return String(format: Localization.batteryLevelFormat, 100 * batteryLevel)
    }

    private var formattedCardReaderFirmware: String {
        settingsController.connectedCardReader?.softwareVersion ?? Localization.firmwareVersionUnknown
    }

    private var isReconnecting: Bool {
        if case .reconnecting = posModel.cardReaderConnectionStatus {
            return true
        }
        return false
    }

    private var shouldShowUpdateFirmwareButton: Bool {
        posModel.isCardReaderUpdateAvailable && !isReconnecting
    }

    @ViewBuilder
    private var cardReaderNameRow: some View {
        VStack(alignment: .leading, spacing: metrics.padding.small) {
            HStack(alignment: .center, spacing: metrics.spacing.medium) {
                VStack(alignment: .leading, spacing: metrics.padding.small) {
                    Text(Localization.readerModelTitle)
                        .font(.posBodyMediumRegular())
                    Text(cardReaderName)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isReconnecting {
                    reconnectingMenuButton
                } else {
                    Button(Localization.cardReaderDisconnectTitle) {
                        posModel.disconnectCardReader()
                    }
                    .buttonStyle(POSInfoCardButtonStyle(size: .compact, variant: .default, isLoading: false))
                }
            }

            POSDivider()
                .padding(.top, metrics.padding.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var reconnectingMenuButton: some View {
        POSMenu {
            POSMenuButton(Localization.cancelReconnectionTitle) {
                isCancellingReconnection = true
                posModel.cancelReconnection()
            }
        } label: {
            HStack(spacing: metrics.spacing.small) {
                ProgressView()
                    .progressViewStyle(POSProgressViewStyle(size: 16, lineWidth: 4))
                Text(isCancellingReconnection ? Localization.cancellingReconnectionTitle : Localization.reconnectingButtonTitle)
            }
            .font(.posBodySmallBold())
            .foregroundColor(.posOnSurface)
            .padding(.vertical, metrics.padding.small)
            .padding(.horizontal, metrics.padding.medium)
            .background(Color.posSurfaceContainerLowest)
            .cornerRadius(POSCornerRadiusStyle.small.value)
            .overlay(
                RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value)
                    .strokeBorder(Color.posOnSurface, lineWidth: 2)
            )
        }
        .accessibilityLabel(isCancellingReconnection ? Localization.cancellingReconnectionTitle : Localization.reconnectingButtonTitle)
        .disabled(isCancellingReconnection)
    }

    var body: some View {
        POSSettingsDetailPage(title: Localization.cardReadersTitle,
                              backgroundColor: backgroundColor,
                              onBack: { navigationPath.removeLast() }) {
            ScrollView {
                VStack(spacing: metrics.spacing.small) {
                    switch posModel.cardReaderConnectionStatus {
                    case .connected, .reconnecting:
                        if shouldShowUpdateFirmwareButton {
                            POSSettingsCardWithIcon(title: Localization.updateFirmwareBannerTitle,
                                                    subtitle: Localization.updateFirmwareBannerSubtitle)
                        }
                        POSInformationCard {
                            VStack(spacing: metrics.spacing.small) {
                                cardReaderNameRow

                                POSInformationCardFieldRow(label: Localization.readerBatteryTitle,
                                                           value: formattedBatteryLevel)

                                POSInformationCardFieldRow(label: Localization.firmwareTitle,
                                                           value: formattedCardReaderFirmware,
                                                           showSeparator: false,
                                                           buttonTitle: shouldShowUpdateFirmwareButton ? Localization.updateFirmwareButtontitle : nil,
                                                           buttonAction: shouldShowUpdateFirmwareButton ? {
                                    posModel.updateCardReaderSoftware()
                                } : nil,
                                                           buttonStyle: .primary)
                            }
                        }
                    default:
                        POSSettingsCard(title: Localization.cardReaderConnectTitle,
                                        subtitle: Localization.cardReaderConnectSubtitle,
                                        action: {
                            posModel.connectCardReader()
                        })
                    }

                    POSSettingsCard(title: Localization.cardReaderDocumentationTitle,
                                    subtitle: Localization.cardReaderDocumentationSubtitle,
                                    action: { showCardReaderDocumentationModal = true })
                    .accessibilityAddTraits(.isButton)
                }
                .padding(.horizontal, metrics.padding.medium)
                .foregroundColor(.posOnSurface)
            }
        }
        .posFullScreenCover(isPresented: $showCardReaderDocumentationModal) {
            SafariView(url: POSConstants.URLs.inPersonPaymentsLearnMoreWCPay.asURL())
        }
    }
}

// MARK: - Receipt printers

private struct POSSettingsPrintersDetailView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor

    let controller: POSPrinterConnectionController

    @Binding var navigationPath: NavigationPath
    @State private var showPrinterSetupModal: Bool = false
    @State private var isCompatiblePrintersNoticeDismissed: Bool = POSCompatiblePrintersNoticePreferences().isDismissed

    var body: some View {
        POSSettingsDetailPage(title: Localization.printersTitle,
                              backgroundColor: backgroundColor,
                              onBack: { navigationPath.removeLast() }) {
            ScrollView {
                VStack(spacing: metrics.spacing.small) {
                    if !controller.isConnected && !isCompatiblePrintersNoticeDismissed {
                        POSCompatiblePrintersNotice(onDismiss: dismissCompatiblePrintersNotice)
                    }
                    printerSection
                }
                .padding(.horizontal, metrics.padding.medium)
                .foregroundColor(.posOnSurface)
            }
        }
    }

    private func dismissCompatiblePrintersNotice() {
        POSCompatiblePrintersNoticePreferences().markDismissed()
        withAnimation {
            isCompatiblePrintersNoticeDismissed = true
        }
    }

    @ViewBuilder
    private var printerSection: some View {
        Group {
            if controller.isConnected {
                POSInformationCard {
                    VStack(spacing: metrics.spacing.small) {
                        printerDetailRows
                    }
                }
            } else {
                POSSettingsCard(title: Localization.printerConnectTitle,
                                subtitle: Localization.printerConnectSubtitle,
                                action: { showPrinterSetupModal = true })
            }
        }
        .posModal(isPresented: $showPrinterSetupModal, style: .receiptPrinterSetup) {
            POSPrinterSetupModal(isPresented: $showPrinterSetupModal, controller: controller, source: .settings)
        }
    }

    @ViewBuilder
    private var printerDetailRows: some View {
        let status = controller.printerStatus
        let firmwareVersion = controller.printerFirmwareVersion
        POSInformationCardFieldRow(label: Localization.printerDeviceNameTitle,
                                   value: controller.connectedPrinterName ?? Localization.printerNotConnected,
                                   showSeparator: status != nil || firmwareVersion != nil,
                                   buttonTitle: Localization.printerDisconnectTitle,
                                   buttonAction: {
            analytics.track(.pointOfSaleReceiptPrinterDisconnectTapped)
            Task {
                await controller.disconnect()
            }
        })
        if let status {
            POSInformationCardFieldRow(label: Localization.printerStatusTitle,
                                       value: Localization.title(for: status),
                                       valueIcon: status.severity.iconName,
                                       valueColor: status.severity.color,
                                       showSeparator: firmwareVersion != nil)
            .accessibilityElement(children: .combine)
        }
        if let firmwareVersion {
            POSInformationCardFieldRow(label: Localization.printerFirmwareTitle,
                                       value: firmwareVersion,
                                       showSeparator: false)
        }
    }
}

private extension POSPrinterStatus.Severity {
    var iconName: String? {
        switch self {
        case .none:
            nil
        case .warning, .error:
            "exclamationmark.triangle.fill"
        }
    }

    var color: Color? {
        switch self {
        case .none:
            nil
        case .warning:
            .posAlert
        case .error:
            .posError
        }
    }
}

// MARK: - Detail page scaffold

/// The shared scaffold for a hardware detail sub-page: a page header with a back button above the
/// page's content, on the settings background. Keeps the per-device pages free of this boilerplate.
private struct POSSettingsDetailPage<Content: View>: View {
    @Environment(\.posMetrics) private var metrics
    let title: String
    let backgroundColor: Color
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: metrics.spacing.none) {
            POSPageHeaderView(
                title: title,
                // No `buttonIcon` override: the default is `chevron.backward`, which mirrors itself
                // in right-to-left layouts. `chevron.left` does not, and pointed the wrong way.
                backButtonConfiguration: .init(state: .enabled, action: onBack))
            .foregroundColor(.posSurface)

            content()
        }
        .background(backgroundColor)
        .posIgnoresHiddenKeyboardSafeArea()
        .navigationBarBackButtonHidden(true)
        .posEdgeSwipeBackAction(onBack: onBack)
    }
}

// MARK: - Navigation
private extension POSSettingsHardwareDetailView {
    enum HardwareDestination: Identifiable, CaseIterable {
        case cardReaders
        case scanners
        case printers

        var id: Self { self }

        var title: String {
            switch self {
            case .cardReaders:
                return Localization.hardwareNavigationCardReaderTitle
            case .scanners:
                return Localization.hardwareNavigationBarcodeTitle
            case .printers:
                return Localization.hardwareNavigationPrinterTitle
            }
        }

        var subtitle: String {
            switch self {
            case .cardReaders:
                return Localization.hardwareNavigationCardReaderSubtitle
            case .scanners:
                return Localization.hardwareNavigationBarcodeSubtitle
            case .printers:
                return Localization.hardwareNavigationPrinterSubtitle
            }
        }
    }

    enum NavigationDestination: Hashable {
        case hardware(HardwareDestination)
    }
}

// MARK: - Barcode scanners

private struct POSSettingsScannersDetailView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor

    @Binding var navigationPath: NavigationPath
    @State private var showBarcodeScanningSetupModal: Bool = false
    @State private var showBarcodeScanningDocumentationModal: Bool = false

    var body: some View {
        POSSettingsDetailPage(title: Localization.scannersTitle,
                              backgroundColor: backgroundColor,
                              onBack: { navigationPath.removeLast() }) {
            VStack(spacing: metrics.spacing.small) {
                ForEach(ScannerDestination.allCases) { destination in
                    POSSettingsCard(
                        title: destination.title,
                        subtitle: destination.subtitle,
                        action: {
                            handleScannerDestination(destination)
                        }
                    )
                }
            }
            .padding(.horizontal, metrics.padding.medium)

            Spacer()
        }
        .posModal(isPresented: $showBarcodeScanningSetupModal, style: .barcodeScannerSetup) {
            POSBarcodeScannerSetup(isPresented: $showBarcodeScanningSetupModal, analytics: analytics)
        }
        .posFullScreenCover(isPresented: $showBarcodeScanningDocumentationModal) {
            SafariView(url: POSConstants.URLs.pointOfSaleBarcodeScannerDocumentation.asURL())
        }
    }
}

private extension POSSettingsScannersDetailView {
    enum ScannerDestination: Identifiable, CaseIterable {
        case setup
        case documentation

        var id: Self { self }

        var title: String {
            switch self {
            case .setup:
                return Localization.scannerSetupTitle
            case .documentation:
                return Localization.scannerDocumentationTitle
            }
        }

        var subtitle: String {
            switch self {
            case .setup:
                return Localization.scannerSetupSubtitle
            case .documentation:
                return Localization.scannerDocumentationSubtitle
            }
        }
    }

    func handleScannerDestination(_ destination: ScannerDestination) {
        switch destination {
        case .setup:
            showBarcodeScanningSetupModal = true
        case .documentation:
            showBarcodeScanningDocumentationModal = true
        }
    }
}

// MARK: - Constants
private extension POSSettingsHardwareDetailView {
    enum Constants {
        static let supportTag = "origin:point-of-sale"
    }

    enum Localization {
        static let hardwareTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareTitle",
            value: "Hardware",
            comment: "Navigation title for the hardware settings list."
        )

        static let hardwareNavigationBarcodeTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationBarcodeTitle",
            value: "Barcode scanners",
            comment: "Navigation title of Barcode scanner settings."
        )

        static let hardwareNavigationCardReaderTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationCardReaderTitle",
            value: "Card readers",
            comment: "Navigation title of Card reader settings."
        )

        static let hardwareNavigationCardReaderSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationCardReaderSubtitle",
            value: "Manage card reader connections",
            comment: "Description of Card reader settings for connections."
        )

        static let hardwareNavigationBarcodeSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationBarcodeSubtitle",
            value: "Configure barcode scanner settings",
            comment: "Description of Barcode scanner settings configuration."
        )

        static let hardwareNavigationPrinterTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationPrinterTitle",
            value: "Receipt printers",
            comment: "Navigation title of Receipt printer settings."
        )

        static let hardwareNavigationPrinterSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.hardwareNavigationPrinterSubtitle",
            value: "Manage receipt printer connections",
            comment: "Description of Receipt printer settings for connections."
        )

        static let supportCancel = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.help.support.cancel",
            value: "Cancel",
            comment: "Button to dismiss the support form from POS settings."
        )
    }
}

private extension POSSettingsCardReadersDetailView {
    enum Localization {
        static let readerModelTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.readerModelTitle.1",
            value: "Device name",
            comment: "Text displayed on Point of Sale settings pointing to the card reader model."
        )

        static let readerBatteryTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.readerBatteryTitle",
            value: "Battery",
            comment: "Text displayed on Point of Sale settings pointing to the card reader battery."
        )

        static let batteryLevelFormat = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.batteryLevelFormat",
            value: "%.0f%%",
            comment: "Format string for displaying battery level percentage in Point of Sale settings. " +
                "Please leave the %.0f%% intact, as it represents the battery percentage."
        )

        static let cardReaderNotConnected = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderNotConnected",
            value: "Reader not connected",
            comment: "Text displayed on Point of Sale settings when the card reader is not connected."
        )

        static let batteryLevelUnknown = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.batteryLevelUnknown",
            value: "Unknown",
            comment: "Text displayed on Point of Sale settings when card reader battery is unknown."
        )

        static let firmwareVersionUnknown = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.firmwareVersionUnknown",
            value: "Unknown",
            comment: "Text displayed on Point of Sale settings when card reader firmware version is unknown."
        )

        static let cardReadersTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReadersTitle",
            value: "Card readers",
            comment: "Navigation title for card readers settings in Point of Sale."
        )

        static let cardReaderDocumentationTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderDocumentationTitle",
            value: "Documentation",
            comment: "Title for card reader documentation option in Point of Sale settings."
        )

        static let cardReaderDocumentationSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderDocumentationSubtitle",
            value: "Learn more about accepting mobile payments",
            comment: "Subtitle describing card reader documentation in Point of Sale settings."
        )

        static let cardReaderConnectTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderConnectTitle",
            value: "Connect card reader",
            comment: "Title for card reader connect button when no reader is connected."
        )

        static let cardReaderDisconnectTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderDisconnectTitle",
            value: "Disconnect reader",
            comment: "Title for card reader disconnect button when reader is already connected."
        )

        static let cardReaderConnectSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cardReaderConnectSubtitle",
            value: "Connect your card reader and start accepting payments",
            comment: "Subtitle for card reader connect button when no reader is connected."
        )

        static let firmwareTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.firmwareTitle",
            value: "Firmware",
            comment: "Title for the card reader firmware section in Point of Sale settings."
        )

        static let updateFirmwareButtontitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.updateFirmwareButtontitle",
            value: "Update firmware",
            comment: "Title of the button to update firmware in Point of Sale settings."
        )

        static let updateFirmwareBannerTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.updateFirmwareBannerTitle",
            value: "Update firmware version",
            comment: "Title for the CTA banner to update firmware in Point of Sale settings."
        )

        static let updateFirmwareBannerSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.updateFirmwareBannerSubtitle",
            value: "Update the firmware version to continue accepting payments.",
            comment: "Subtitle for the CTA banner to update firmware in Point of Sale settings."
        )

        static let reconnectingButtonTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.reconnectingButtonTitle",
            value: "Reconnecting…",
            comment: "Button title shown when card reader is reconnecting in POS settings."
        )

        static let cancelReconnectionTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cancelReconnectionTitle",
            value: "Cancel reconnection",
            comment: "Menu option to cancel card reader reconnection in POS settings."
        )

        static let cancellingReconnectionTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.cancellingReconnectionTitle",
            value: "Cancelling…",
            comment: "Button title shown when card reader reconnection is being cancelled in POS settings."
        )
    }
}

private extension POSSettingsScannersDetailView {
    enum Localization {
        static let scannersTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.scannersTitle",
            value: "Barcode scanners",
            comment: "Navigation title for barcode scanners settings in Point of Sale."
        )

        static let scannerSetupTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.scannerSetupTitle",
            value: "Scanner Setup",
            comment: "Title for scanner setup option in barcode scanners settings in Point of Sale."
        )

        static let scannerSetupSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.scannerSetupSubtitle",
            value: "Configure and test your barcode scanner",
            comment: "Subtitle describing scanner setup in Point of Sale settings."
        )

        static let scannerDocumentationTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.scannerDocumentationTitle",
            value: "Documentation",
            comment: "Title for barcode scanner documentation option in Point of Sale settings."
        )

        static let scannerDocumentationSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.scannerDocumentationSubtitle",
            value: "Learn more about barcode scanning in POS",
            comment: "Subtitle describing barcode scanner documentation in Point of Sale settings."
        )
    }
}

private extension POSSettingsPrintersDetailView {
    enum Localization {
        static let printersTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printersTitle",
            value: "Receipt printers",
            comment: "Navigation title for receipt printers settings in Point of Sale."
        )

        static let printerConnectTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerConnectTitle",
            value: "Connect printer",
            comment: "Title for the receipt printer connect button when no printer is connected."
        )

        static let printerConnectSubtitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerConnectSubtitle",
            value: "Connect your receipt printer and start printing receipts",
            comment: "Subtitle for the receipt printer connect button when no printer is connected."
        )

        static let printerDeviceNameTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerDeviceNameTitle",
            value: "Device name",
            comment: "Label for the connected receipt printer's name in Point of Sale settings."
        )

        static let printerNotConnected = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerNotConnected",
            value: "Printer not connected",
            comment: "Text shown when no receipt printer is connected in Point of Sale settings."
        )

        static let printerDisconnectTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerDisconnectTitle",
            value: "Disconnect printer",
            comment: "Title for the receipt printer disconnect button when a printer is connected."
        )

        static let printerStatusTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerStatusTitle",
            value: "Status",
            comment: "Label for the connected receipt printer's status in Point of Sale settings."
        )

        static let printerFirmwareTitle = NSLocalizedString(
            "pointOfSaleSettingsHardwareDetailView.printerFirmwareTitle",
            value: "Firmware",
            comment: "Label for the connected receipt printer's firmware version in Point of Sale settings."
        )

        static func title(for status: POSPrinterStatus) -> String {
            switch status {
            case .ready:
                NSLocalizedString("pointOfSaleSettingsHardwareDetailView.printerStatusReady",
                                  value: "Ready",
                                  comment: "Receipt printer status in Point of Sale settings when it can print.")
            case .paperLow:
                NSLocalizedString("pointOfSaleSettingsHardwareDetailView.printerStatusPaperLow",
                                  value: "Paper low",
                                  comment: "Receipt printer status in Point of Sale settings when its paper roll is nearly empty.")
            case .paperOut:
                NSLocalizedString("pointOfSaleSettingsHardwareDetailView.printerStatusPaperOut",
                                  value: "Paper out",
                                  comment: "Receipt printer status in Point of Sale settings when it has no paper.")
            case .coverOpen:
                NSLocalizedString("pointOfSaleSettingsHardwareDetailView.printerStatusCoverOpen",
                                  value: "Cover open",
                                  comment: "Receipt printer status in Point of Sale settings when its cover is open.")
            }
        }
    }
}

private extension POSSettingsCardReadersDetailView {
    struct POSSettingsCardWithIcon: View {
        private enum Constants {
            static let iconSize: CGFloat = 36
        }

        @Environment(\.posMetrics) private var metrics
        let title: String
        let subtitle: String

        init(title: String, subtitle: String) {
            self.title = title
            self.subtitle = subtitle
        }

        var body: some View {
            HStack(alignment: .center, spacing: metrics.padding.medium) {
                Image(systemName: "info.circle")
                    .font(.posBodyLargeBold)
                    .foregroundStyle(Color.posOnSurface)
                    .frame(width: Constants.iconSize, height: Constants.iconSize)

                VStack(alignment: .leading, spacing: metrics.padding.xSmall) {
                    Text(title)
                        .font(.posBodyLargeBold)
                        .foregroundStyle(Color.posOnSurface)
                    Text(subtitle)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(.secondary)
                }
            }
            .posPadding(\.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.posSurfaceContainerLowest)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .posItemCardBorderStyles()
            .accessibilityLabel("\(title), \(subtitle)")
        }
    }
}

#if DEBUG
private extension View {
    @MainActor
    func posHardwareDetailPreviewEnvironment() -> some View {
        posRootModal()
            .environmentObject(POSModalManager())
            .environmentObject(POSFullScreenCoverManager())
            .environment(POSPreviewHelpers.makePreviewAggregateModel())
    }
}

#Preview {
    @Previewable @State var navigationPath = NavigationPath()
    NavigationStack(path: $navigationPath) {
        POSSettingsHardwareDetailView(settingsController: POSSettingsPreviewController.withPrinter(), navigationPath: $navigationPath)
    }
    .posHardwareDetailPreviewEnvironment()
}

#Preview("Card readers") {
    POSSettingsCardReadersDetailView(settingsController: POSSettingsPreviewController(),
                                     navigationPath: .constant(NavigationPath([0])),
                                     isCancellingReconnection: .constant(false))
        .posHardwareDetailPreviewEnvironment()
}

#Preview("Barcode scanners") {
    POSSettingsScannersDetailView(navigationPath: .constant(NavigationPath([0])))
        .posHardwareDetailPreviewEnvironment()
}

#Preview("Receipt printers") {
    POSSettingsPrintersDetailView(controller: POSPrinterConnectionController(service: POSReceiptPrinterPreviewService(), analytics: EmptyPOSAnalytics()),
                                  navigationPath: .constant(NavigationPath([0])))
        .posHardwareDetailPreviewEnvironment()
}
#endif
