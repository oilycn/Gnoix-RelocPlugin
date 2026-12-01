import Foundation
import GnoixPluginKit

/// 宿主通过 NSClassFromString("GnoixRelocPlugin") 找到插件入口。
@objc(GnoixRelocPlugin)
public final class GnoixRelocPluginEntry: NSObject, GnoixPluginEntryPoint {
    @MainActor
    public static func register() {
        RelocModuleRegistrar.register(routing: RelocRouterProxy.shared)
    }
}

@MainActor
private final class RelocRouterProxy: NSObject, GnoixHostRouting {
    static let shared = RelocRouterProxy()
    func requestSearch() {}
    func requestHistory() {}
    func contentDidLoad(moduleID: String) {}
    func requestSettings() {}
}
