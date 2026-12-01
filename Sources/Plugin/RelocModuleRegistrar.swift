import SwiftUI
import GnoixPluginKit

@MainActor
public enum RelocModuleRegistrar: GnoixModuleRegistrar {
    public static var registrationOrder: Int { 40 }

    public static func register(routing: GnoixHostRouting) {
        guard !ModuleRegistry.shared.contains(id: RelocModule.moduleID) else { return }
        let module = RelocModule()
        ModuleRegistry.shared.register(
            RegisteredModule(
                descriptor: RelocModule.descriptor,
                capabilities: RelocModule.capabilities,
                makeModule: { module }
            )
        )

        ModuleSettingsRegistry.shared.register(
            ModuleSettingsEntry(
                moduleID: RelocModule.moduleID,
                title: "定位凭据",
                iconSystemName: "key.fill",
                tintColor: .blue,
                destination: { AnyView(RelocSettingsView()) }
            )
        )
    }
}
