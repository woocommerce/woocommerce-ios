import Yosemite

final class MockPluginsService: PluginsServiceProtocol {
    var pluginToReturn: SystemPlugin = .fake()
    var pluginsToReturnForLoadPluginInStorageByPlugin: [Plugin: SystemPlugin?] = [:]
    private(set) var spyLoadedSiteID: Int64?
    private(set) var spyLoadedIsActive: Bool?

    func waitForPluginInStorage(siteID: Int64, pluginPath: String, isActive: Bool) async -> SystemPlugin {
        pluginToReturn
    }

    func loadPluginInStorage(siteID: Int64, plugin: Yosemite.Plugin, isActive: Bool?) -> SystemPlugin? {
        spyLoadedSiteID = siteID
        spyLoadedIsActive = isActive
        return pluginsToReturnForLoadPluginInStorageByPlugin[plugin].flatMap { $0 }
    }
}

extension MockPluginsService {
    func setMockPlugin(_ plugin: Plugin, systemPlugin: SystemPlugin?) {
        pluginsToReturnForLoadPluginInStorageByPlugin[plugin] = systemPlugin
    }
}
