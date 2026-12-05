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

    public func moduleDidActivate() {}

    public func moduleDidDeactivate() {}
}
