import Foundation

/// Reloc 核心里的少量展示文案。
/// 插件不依赖宿主 Localizable.strings，避免把 Reloc 的资源一起搬进来。
enum L10n {
    private static let table: [String: String] = [
        "mode.fixed": "定点",
        "mode.route": "轨迹",
        "mode.joystick": "摇杆",
        "route.goal.none": "不限制",
        "route.goal.distance": "目标里程",
        "route.goal.laps": "目标圈数",
        "route.creation.road": "贴路规划",
        "route.creation.freehand": "手绘轨迹",
        "route.preset.walking": "步行",
        "route.preset.running": "跑步",
        "route.preset.cycling": "骑行",
        "route.preset.driving": "驾车",
        "route.loop.once": "单次",
        "route.loop.round_trip": "折返",
        "route.loop.closed": "闭合循环"
    ]

    static func tr(_ key: String) -> String {
        table[key] ?? key
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), arguments: args)
    }
}
