import Combine
import Foundation
import Yosemite
import struct Storage.GeneralAppSettingsStorage

final class ApplicationPasswordsExperimentState {
    private let stores: StoresManager
    private let availabilityChecker: ApplicationPasswordsExperimentAvailabilityCheckerProtocol
    private let generalAppSettings: GeneralAppSettingsStorage

    private var experimentalFlagSubscription: AnyCancellable?

    private static let isSupportSession: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-support-session")
        #else
        return false
        #endif
    }()

    init(
        stores: StoresManager = ServiceLocator.stores,
        availabilityChecker: ApplicationPasswordsExperimentAvailabilityCheckerProtocol = ApplicationPasswordsExperimentAvailabilityChecker(),
        generalAppSettings: GeneralAppSettingsStorage = ServiceLocator.generalAppSettings
    ) {
        self.stores = stores
        self.availabilityChecker = availabilityChecker
        self.generalAppSettings = generalAppSettings
        observeExperimentalFlag()
    }

    @Published private(set) var isAvailableAndEnabled: Bool = true

    @MainActor
    private var isEnabled: Bool {
        get async {
            guard !Self.isSupportSession else {
                return false
            }
            return await withCheckedContinuation { continuation in
                stores.dispatch(
                    AppSettingsAction.getAppPasswordsExperimentSettingState { isOn in
                        continuation.resume(with: .success(isOn))
                    }
                )
            }
        }
    }

    private func updateAvailability() {
        Task { @MainActor in
            let isAvailable = availabilityChecker.isAvailable
            let isEnabled = await isEnabled
            isAvailableAndEnabled = isAvailable && isEnabled
        }
    }

    private func observeExperimentalFlag() {
        experimentalFlagSubscription = generalAppSettings
            .betaFeatureEnabledPublisher(
                .applicationPasswords
            )
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.updateAvailability()
            }
    }
}

protocol ApplicationPasswordsExperimentAvailabilityCheckerProtocol {
    var isAvailable: Bool { get }
}

final class ApplicationPasswordsExperimentAvailabilityChecker: ApplicationPasswordsExperimentAvailabilityCheckerProtocol {
    private let stores: StoresManager

    init(stores: StoresManager = ServiceLocator.stores) {
        self.stores = stores
    }

    var isAvailable: Bool {
        !stores.isAuthenticatedWithoutWPCom
    }
}
