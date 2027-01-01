import CocoaLumberjackSwift
import Foundation
import Yosemite
import class WooFoundation.VersionHelpers

enum PluginVersionResult {
    case compatible
    case incompatible(currentVersion: String, requiredVersion: String)
}

protocol PluginVersionCheckerProtocol {
    func checkCompatibility() async throws -> PluginVersionResult
}

@MainActor
final class PluginVersionChecker: PluginVersionCheckerProtocol {
    private let siteID: Int64
    private let plugin: Plugin
    private let minimumVersion: String
    private let stores: StoresManager

    init(siteID: Int64,
         plugin: Plugin,
         minimumVersion: String,
         stores: StoresManager = ServiceLocator.stores) {
        self.siteID = siteID
        self.plugin = plugin
        self.minimumVersion = minimumVersion
        self.stores = stores
    }

    func checkCompatibility() async throws -> PluginVersionResult {
        let systemPlugin = try await fetchPlugin()

        let isSupported = VersionHelpers.isVersionSupported(
            version: systemPlugin.version,
            minimumRequired: minimumVersion
        )

        if isSupported {
            DDLogDebug("Plugin compatibility: \(systemPlugin.plugin) \(systemPlugin.version) meets minimum \(minimumVersion)")
            return .compatible
        } else {
            DDLogDebug("Plugin compatibility: \(systemPlugin.plugin) \(systemPlugin.version) below minimum \(minimumVersion)")
            return .incompatible(
                currentVersion: systemPlugin.version,
                requiredVersion: minimumVersion
            )
        }
    }
}

private extension PluginVersionChecker {
    func fetchPlugin() async throws -> SystemPlugin {
        let systemInfo = try await syncSystemInformation()

        guard let systemPlugin = systemInfo.systemPlugins.installedPlugin(plugin) else {
            throw PluginVersionError.pluginNotFound
        }

        return systemPlugin
    }

    func syncSystemInformation() async throws -> SystemInformation {
        try await withCheckedThrowingContinuation { continuation in
            let action = SystemStatusAction.synchronizeSystemInformation(siteID: siteID) { result in
                continuation.resume(with: result)
            }
            stores.dispatch(action)
        }
    }
}

enum PluginVersionError: Error {
    case pluginNotFound
}

// MARK: - Plugin Version Checker Factory

protocol PluginVersionCheckerFactoryProtocol {
    @MainActor
    func makeChecker(siteID: Int64, plugin: Plugin, minimumVersion: String) -> PluginVersionCheckerProtocol
}

final class PluginVersionCheckerFactory: PluginVersionCheckerFactoryProtocol {
    @MainActor
    func makeChecker(siteID: Int64, plugin: Plugin, minimumVersion: String) -> PluginVersionCheckerProtocol {
        PluginVersionChecker(siteID: siteID, plugin: plugin, minimumVersion: minimumVersion)
    }
}
