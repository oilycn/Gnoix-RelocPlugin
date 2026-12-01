import SwiftUI
import GnoixPluginKit

@MainActor
public final class RelocModule: GnoixModule {
    public static let moduleID = "reloc"

    public static var descriptor: GnoixModuleDescriptor {
        GnoixModuleDescriptor(
            id: moduleID,
            title: "定位",
            iconSystemName: "location.fill",
            order: 40
        )
    }

    public static var capabilities: Set<GnoixCapability> { [] }

    private var context: GnoixModuleContext?

    public init() {}

    public func makeRootView(context: GnoixModuleContext) -> AnyView {
        self.context = context
        return AnyView(RelocRootView())
    }

    public func moduleDidActivate() {
        context?.logger.log("定位模块已激活", level: .info, tag: "Reloc")
    }

    public func moduleDidDeactivate() {
        context?.logger.log("定位模块已挂起（会话继续在后台运行）", level: .info, tag: "Reloc")
    }
}
