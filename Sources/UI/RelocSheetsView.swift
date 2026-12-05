import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Library Sheet (Favorites, Saved Routes & GPX, History)

struct RelocLibrarySheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case favorites = "收藏地点"
        case routes = "路线 / GPX"
        case history = "历史记录"
        var id: String { rawValue }
    }

    @ObservedObject var model: RelocViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab = .favorites
    @State private var filterText = ""
    @State private var showingAddFavorite = false
    @State private var showingSaveRoute = false
    @State private var showingGPXImporter = false
    @State private var exportedGPXURL: URL?
    @State private var showingGPXShare = false

    @State private var newFavName = ""
    @State private var newFavTag = "常用"
    @State private var newFavNote = ""
    @State private var newRouteName = ""

    private var filteredFavorites: [RelocSavedLocation] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return model.favorites }
        return model.favorites.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.tag.localizedCaseInsensitiveContains(q)
                || $0.note.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                switch selectedTab {
                case .favorites:
                    favoritesList
                case .routes:
                    routesList
                case .history:
                    historyList
                }
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("地点与路线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selectedTab == .favorites {
                        Button {
                            newFavName = model.targetPlaceName
                            newFavTag = "常用"
                            newFavNote = ""
                            showingAddFavorite = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    } else if selectedTab == .routes {
                        Menu {
                            Button {
                                showingGPXImporter = true
                            } label: {
                                Label("导入 GPX 文件", systemImage: "square.and.arrow.down")
                            }
                            if model.canStartRoute {
                                Button {
                                    newRouteName = ""
                                    showingSaveRoute = true
                                } label: {
                                    Label("收藏当前轨迹", systemImage: "bookmark.fill")
                                }
                                Button {
                                    if let url = model.exportCurrentRouteGPX() {
                                        exportedGPXURL = url
                                        showingGPXShare = true
                                    }
                                } label: {
                                    Label("导出当前轨迹为 GPX", systemImage: "square.and.arrow.up")
                                }
                            }
                        } label: {
                            Image(systemName: "plus")
                        }
                    } else if !model.history.isEmpty {
                        Button("清空", role: .destructive) {
                            model.clearHistory()
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingGPXImporter,
                allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    model.importGPX(from: url)
                    dismiss()
                }
            }
            .sheet(isPresented: $showingGPXShare) {
                if let url = exportedGPXURL {
                    RelocActivityShareSheet(items: [url])
                }
            }
            .sheet(isPresented: $showingAddFavorite) {
                NavigationStack {
                    Form {
                        Section("收藏当前坐标") {
                            TextField("名称（如：公司、西湖）", text: $newFavName)
                            Picker("分组标签", selection: $newFavTag) {
                                ForEach(RelocSavedLocation.defaultTags, id: \.self) { tag in
                                    Text(tag).tag(tag)
                                }
                            }
                            TextField("备注（可选）", text: $newFavNote)
                        }
                        Section("坐标预览 (WGS-84)") {
                            Text("\(model.coordinateText)  ·  海拔 \(Int(model.altitude)) m")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    .navigationTitle("新增收藏")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("取消") { showingAddFavorite = false }
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("保存") {
                                model.addFavorite(name: newFavName, tag: newFavTag, note: newFavNote)
                                showingAddFavorite = false
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .alert("收藏当前轨迹", isPresented: $showingSaveRoute) {
                TextField("路线名称", text: $newRouteName)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    model.saveCurrentRoute(name: newRouteName)
                }
            } message: {
                Text("将当前规划好的轨迹保存到路线库，随时一键加载。")
            }
        }
    }

    private var favoritesList: some View {
        List {
            if !model.favorites.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("筛选收藏地点或标签", text: $filterText)
                    }
                }
            }

            if filteredFavorites.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "star.slash")
                            .font(.system(size: 28))
                            .foregroundColor(.secondary)
                        Text(model.favorites.isEmpty ? "暂无收藏地点" : "没有匹配的收藏")
                            .font(.system(size: 14, weight: .medium))
                        Text("点击右上角 + 或地图右侧星标即可一键收藏当前位置")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(filteredFavorites) { item in
                        Button {
                            model.applySavedLocation(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(.orange)
                                    .frame(width: 30, height: 30)
                                    .background(Color.orange.opacity(0.12))
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text(item.tag)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundColor(.blue)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.blue.opacity(0.1))
                                            .clipShape(Capsule())
                                    }
                                    Text(String(format: "%.5f, %.5f", item.latitude, item.longitude))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    if !item.note.isEmpty {
                                        Text(item.note)
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.deleteFavorite(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var routesList: some View {
        List {
            Section {
                Button {
                    showingGPXImporter = true
                } label: {
                    Label("从文件导入 GPX 轨迹 (.gpx)", systemImage: "square.and.arrow.down")
                }

                if model.canStartRoute {
                    Button {
                        newRouteName = ""
                        showingSaveRoute = true
                    } label: {
                        Label("收藏当前轨迹（\(RouteGeometry.formatDistance(model.routeTotalDistanceMeters))）", systemImage: "bookmark.fill")
                    }
                    Button {
                        if let url = model.exportCurrentRouteGPX() {
                            exportedGPXURL = url
                            showingGPXShare = true
                        }
                    } label: {
                        Label("导出当前轨迹为 GPX", systemImage: "square.and.arrow.up")
                    }
                }
            }

            Section("已收藏路线") {
                if model.savedRoutes.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.system(size: 26))
                            .foregroundColor(.secondary)
                        Text("暂无收藏路线")
                            .font(.system(size: 14, weight: .medium))
                        Text("在「轨迹」模式规划贴路路线、手绘跑道或导入 GPX 后即可收藏")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else {
                    ForEach(model.savedRoutes) { route in
                        Button {
                            model.loadSavedRoute(route)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: route.preset.systemImage)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.blue)
                                    .frame(width: 32, height: 32)
                                    .background(Color.blue.opacity(0.12))
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(route.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.primary)
                                    HStack(spacing: 6) {
                                        Text(RouteGeometry.formatDistance(route.totalDistanceMeters))
                                        Text("·")
                                        Text(route.preset.title)
                                        Text("·")
                                        Text(route.loopMode.title)
                                        if route.isFreehand {
                                            Text("· 手绘")
                                        }
                                    }
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(.blue)
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.deleteSavedRoute(route)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var historyList: some View {
        List {
            if model.history.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.system(size: 26))
                            .foregroundColor(.secondary)
                        Text("暂无定位历史")
                            .font(.system(size: 14, weight: .medium))
                        Text("每次开始定位都会自动记录，方便下次一键回到这里")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(model.history) { item in
                        Button {
                            model.applyHistoryItem(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 14))
                                    .foregroundColor(.indigo)
                                    .frame(width: 30, height: 30)
                                    .background(Color.indigo.opacity(0.12))
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text(String(format: "%.5f, %.5f", item.latitude, item.longitude))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

// MARK: - Route Options Sheet

struct RelocRouteOptionsSheet: View {
    @ObservedObject var model: RelocViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("运动方式与速度") {
                    Picker("预设", selection: $model.routePreset) {
                        ForEach(RouteTransportPreset.allCases) { preset in
                            Label(preset.title, systemImage: preset.systemImage).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(model.routePreset.usesPaceControl ? "配速 / 速度" : "巡航速度")
                                .font(.system(size: 13))
                            Spacer()
                            if model.routePreset.usesPaceControl,
                               let pace = RouteGeometry.formatPacePerKm(model.routeSpeedMps) {
                                Text("\(pace)  (\(RouteGeometry.formatSpeedKmh(model.routeSpeedMps)))")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.blue)
                            } else {
                                Text(RouteGeometry.formatSpeedKmh(model.routeSpeedMps))
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.blue)
                            }
                        }
                        Slider(
                            value: Binding(
                                get: { model.routeSpeedKmh },
                                set: { model.setRouteSpeedKmh($0) }
                            ),
                            in: model.routePreset.speedRangeKmh,
                            step: model.routePreset.speedStepKmh
                        )
                    }

                    // 快捷配速/速度胶囊
                    if !model.routePreset.quickPacePresetsSeconds.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.routePreset.quickPacePresetsSeconds, id: \.self) { sec in
                                    Button(RouteGeometry.formatPaceSeconds(sec)) {
                                        model.routeSpeedMps = 1000.0 / Double(sec)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    } else if !model.routePreset.quickSpeedPresetsKmh.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.routePreset.quickSpeedPresetsKmh, id: \.self) { kmh in
                                    Button("\(Int(kmh)) km/h") {
                                        model.setRouteSpeedKmh(kmh)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                Section("循环与停止目标") {
                    Picker("循环模式", selection: $model.routeLoopMode) {
                        ForEach(RouteLoopMode.allCases) { loop in
                            Text(loop.title).tag(loop)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("停止目标", selection: $model.routeStopGoalKind) {
                        ForEach(RouteStopGoalKind.allCases) { goal in
                            Text(goal.title).tag(goal)
                        }
                    }

                    if model.routeStopGoalKind == .distance {
                        HStack {
                            Text("目标里程")
                            Spacer()
                            Stepper(
                                String(format: "%.1f km", model.routeTargetDistanceKm),
                                value: $model.routeTargetDistanceKm,
                                in: 0.5...100.0,
                                step: 0.5
                            )
                        }
                    } else if model.routeStopGoalKind == .laps {
                        Stepper("目标圈数：\(model.routeTargetLaps) 圈", value: $model.routeTargetLaps, in: 1...50)
                    }

                    if !model.isRunning && model.canStartRoute {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("起点位置")
                                    .font(.system(size: 13))
                                Spacer()
                                Text("\(Int((model.routeStartProgress * 100).rounded()))%")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Slider(value: $model.routeStartProgress, in: 0.0...0.95, step: 0.05)
                        }
                    }
                }

                Section("拟真运动") {
                    Toggle("自然配速波动与弯道减速", isOn: $model.routeRealisticMotion)
                    Toggle("模拟红绿灯 / 途中短停", isOn: $model.routeBriefStops)
                }
            }
            .navigationTitle("轨迹参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Unified Settings & Diagnostics Sheet

struct RelocUnifiedSettingsSheet: View {
    @ObservedObject var model: RelocViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var manualLat = ""
    @State private var manualLon = ""

    var body: some View {
        NavigationStack {
            Form {
                // 1. MFi Credentials
                Section("MFi-v3 凭据") {
                    NavigationLink {
                        RelocSettingsView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: model.hasCredentials ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                                .foregroundColor(model.hasCredentials ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.hasCredentials ? "凭据已就绪" : "尚未导入凭据")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(model.hasCredentials ? "点击管理或重新导入 .p7b / .pk8" : "必须导入 certificate.p7b 与 identity.pk8")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                // 2. Anti-Snapback (Zero Manual Toggle Solution)
                Section {
                    HStack {
                        Label("防回弹检测", systemImage: "shield.lefthalf.filled")
                        Spacer()
                        antiSnapbackBadge
                    }
                    NavigationLink {
                        RelocAntiSnapbackRulesView()
                    } label: {
                        Label("配置防回弹规则（全球一键免关定位）", systemImage: "doc.badge.gearshape")
                    }
                    Toggle(isOn: $model.smartRelayEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("15–80 km 智能接力跃迁")
                            Text("未开防回弹规则时，自动分段跨越 15 km 限制，免手动关定位")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("一键防回弹（免关定位）")
                }

                // 3. Anti-Detection & Behavior
                Section("高级选项") {
                    Toggle(isOn: $model.microJitterEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("静止微抖动")
                            Text("模拟真实 GNSS 亚米级漂移，避免坐标完全锁死")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    Toggle(isOn: $model.hideBackgroundIndicator) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("隐藏后台蓝标 / 灵动岛")
                            Text("需授予「始终」定位权限才能完全隐藏系统蓝标")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("目标海拔")
                            Spacer()
                            Text("\(Int(model.altitude)) m")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        Slider(value: Binding(
                            get: { model.altitude },
                            set: { model.updateAltitude($0) }
                        ), in: -100...8000, step: 1)
                    }
                }

                // 4. Manual WGS-84 Input
                Section("手动输入 WGS-84 坐标") {
                    HStack {
                        TextField("纬度", text: $manualLat)
                            .keyboardType(.numbersAndPunctuation)
                        Divider()
                        TextField("经度", text: $manualLon)
                            .keyboardType(.numbersAndPunctuation)
                        Button("跳转") {
                            if let la = Double(manualLat), let lo = Double(manualLon),
                               (-90...90).contains(la), (-180...180).contains(lo) {
                                model.setTarget(latitude: la, longitude: lo, fromMap: false)
                                model.recenterOnTarget()
                                dismiss()
                            } else {
                                model.showToast("请输入有效的经纬度")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                // 5. Live Diagnostics & Protocol Logs
                Section("实时链路诊断") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        diagBadge("链路", model.linkReady ? "已连接" : "未连接", color: model.linkReady ? .blue : .secondary)
                        diagBadge("鉴权", model.authenticated ? "已通过" : "未通过", color: model.authenticated ? .green : .secondary)
                        diagBadge("报文", "\(model.packetsAcknowledged)", color: .purple)
                        diagBadge("来源", model.coreLocationByAccessory ? "外设 GPS" : "本机定位",
                                  color: model.coreLocationByAccessory ? .green : .orange)
                    }
                    if model.isRunning {
                        HStack {
                            Text("实测坐标")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(model.measuredCoordinateText)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        Button {
                            model.sessionNudge()
                        } label: {
                            Label("手动刷新外设接管", systemImage: "arrow.clockwise")
                        }
                    }
                }

                Section("协议日志") {
                    if model.logs.isEmpty {
                        Text("暂无日志")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(Array(model.logs.suffix(25).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(line.hasPrefix("⚠️") ? .orange : .secondary)
                        }
                    }
                }
            }
            .navigationTitle("定位设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                manualLat = String(format: "%.6f", model.targetWGS84.latitude)
                manualLon = String(format: "%.6f", model.targetWGS84.longitude)
                model.refreshCredentials()
                model.refreshAntiSnapbackStatus()
            }
        }
    }

    @ViewBuilder
    private var antiSnapbackBadge: some View {
        switch model.antiSnapbackStatus {
        case .blocked:
            Label("已生效", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.green)
        case .open:
            Text("未屏蔽 gs-loc")
                .font(.system(size: 12))
                .foregroundColor(.orange)
        case .offline:
            Text("离线模式")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        case .unknown:
            ProgressView()
                .scaleEffect(0.75)
        }
    }

    private func diagBadge(_ title: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
    }
}

// MARK: - Far Distance Sheet

struct RelocFarDistanceSheet: View {
    @ObservedObject var model: RelocViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingRules = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("目标距真实位置超过 15 km，iOS 会通过 gs-loc 校验周边 Wi-Fi/基站并拉回位置。推荐一次性配置防回弹规则，之后全球任意距离均可一键秒成功，永远不需要再手动关定位。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    if model.antiSnapbackStatus == .blocked {
                        Label("已检测到防回弹规则生效，现在可直接重试！", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.green)
                    }
                }

                Section("推荐 · 一次配置，永久免关定位") {
                    Text("仅拒绝 gs-loc.apple.com 与 gs-loc-cn.apple.com，完全不影响 Apple 地图、搜索与导航。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Button {
                        model.copyProxyRules(.surge)
                    } label: {
                        Label("一键复制 Surge / 小火箭规则", systemImage: "doc.on.doc")
                    }
                    Button {
                        showingRules = true
                    } label: {
                        Label("导出模块文件 / 查看全部格式", systemImage: "shield.lefthalf.filled")
                    }
                }

                Section("极速方案 · 关闭定位自动刷新（约 2 秒）") {
                    Text("前往系统「设置 → 隐私与安全性 → 定位服务」直接关闭定位；关闭瞬间插件会在后台自动完成外设刷新并在约 2 秒后发通知提醒，直接重新打开定位即可立即生效，无需切回 App 也无需等待 18 秒。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Button {
                        model.launchFarDistanceRefresh()
                    } label: {
                        Label(model.awaitingFarRefreshStatus ? "等待定位服务关闭并自动刷新…" : "尝试打开系统定位服务",
                              systemImage: "gearshape")
                    }
                    .disabled(model.awaitingFarRefreshStatus)
                }

                Section {
                    Button {
                        model.sessionNudge()
                        dismiss()
                    } label: {
                        Label("已开启规则，立即重新接管", systemImage: "arrow.clockwise")
                    }
                }
            }
            .navigationTitle("超远距离免回弹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showingRules) {
                NavigationStack {
                    RelocAntiSnapbackRulesView()
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("关闭") { showingRules = false }
                            }
                        }
                }
            }
            .alert("请手动打开系统定位服务", isPresented: $model.locationServicesHelpNeeded) {
                Button("复制快捷指令链接") {
                    model.copyLocationServicesShortcutURL()
                }
                Button("好", role: .cancel) {}
            } message: {
                Text("当前 iOS 版本不允许 App 直接跳进系统定位服务页。\n请手动打开「设置 → 隐私与安全性 → 定位服务」，关闭约 \(model.farRefreshCountdown) 秒后再重新打开；返回 Gnoix 后会自动刷新接管。")
            }
        }
    }
}

// MARK: - MFi Credential Settings View

struct RelocSettingsView: View {
    private enum ImportMode {
        case batch
        case single(RelocCredentialStore.CredentialKind)
    }

    @State private var status = RelocCredentialStore.shared.statusText
    @State private var hasCredentials = RelocCredentialStore.shared.hasCredentials
    @State private var certPath = RelocCredentialStore.shared.certificateURL?.path
    @State private var keyPath = RelocCredentialStore.shared.identityURL?.path
    @State private var validationMessage: String?
    @State private var validationPassed = false
    @State private var isImporterPresented = false
    @State private var pendingImportMode: ImportMode = .batch
    @State private var alertTitle = "提示"
    @State private var alertMessage: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: hasCredentials ? (validationPassed ? "checkmark.shield.fill" : "exclamationmark.shield.fill") : "exclamationmark.triangle.fill")
                        .foregroundColor(hasCredentials ? (validationPassed ? .green : .orange) : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status)
                        if let validationMessage {
                            Text(validationMessage)
                                .font(.system(size: 11))
                                .foregroundColor(validationPassed ? .green : .red)
                        }
                    }
                }
                Button {
                    pendingImportMode = .batch
                    isImporterPresented = true
                } label: {
                    Label("一键同时导入 (.p7b + .pk8)", systemImage: "doc.on.doc.fill")
                }
                Button("单独导入 certificate.p7b") {
                    pendingImportMode = .single(.certificate)
                    isImporterPresented = true
                }
                Button("单独导入 identity.pk8") {
                    pendingImportMode = .single(.identity)
                    isImporterPresented = true
                }
            } header: {
                Text("MFi-v3 凭据")
            } footer: {
                Text("支持在文件选择器中同时选中 certificate.p7b 与 identity.pk8 一次性导入；也可放入 Documents/Reloc/MFi/。")
            }

            Section("当前路径") {
                if let certPath {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("certificate.p7b").font(.system(size: 11, weight: .semibold))
                        Text(certPath).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    }
                }
                if let keyPath {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("identity.pk8").font(.system(size: 11, weight: .semibold))
                        Text(keyPath).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    }
                }
                if certPath == nil && keyPath == nil {
                    Text("尚未导入任何凭据文件")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("定位凭据")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: true
        ) { result in
            handleImportResult(result)
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .onAppear { refreshState() }
    }

    private func refreshState() {
        let store = RelocCredentialStore.shared
        status = store.statusText
        hasCredentials = store.hasCredentials
        certPath = store.certificateURL?.path
        keyPath = store.identityURL?.path
        if store.hasCredentials {
            do {
                _ = try store.loadSignerOrThrow()
                validationPassed = true
                validationMessage = "证书与私钥格式及配对校验通过"
            } catch {
                validationPassed = false
                validationMessage = "凭据校验失败：\(error.localizedDescription)"
            }
        } else {
            validationPassed = false
            validationMessage = nil
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            var importedNames: [String] = []
            var firstError: String?

            switch pendingImportMode {
            case .single(let kind):
                if let url = urls.first {
                    do {
                        _ = try RelocCredentialStore.shared.importFile(from: url, kind: kind)
                        importedNames.append(kind.rawValue)
                    } catch {
                        firstError = error.localizedDescription
                    }
                }
            case .batch:
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    let name = url.lastPathComponent.lowercased()
                    let kind: RelocCredentialStore.CredentialKind?
                    if ext == "p7b" || name.contains("cert") {
                        kind = .certificate
                    } else if ext == "pk8" || name.contains("identity") || name.contains("key") {
                        kind = .identity
                    } else {
                        kind = nil
                    }
                    if let kind {
                        do {
                            _ = try RelocCredentialStore.shared.importFile(from: url, kind: kind)
                            importedNames.append(kind.rawValue)
                        } catch {
                            firstError = firstError ?? error.localizedDescription
                        }
                    }
                }
                if importedNames.isEmpty && firstError == nil {
                    firstError = "未识别到 .p7b 或 .pk8 文件，请使用下方「单独导入」。"
                }
            }

            refreshState()
            if let firstError {
                alertTitle = "导入失败"
                alertMessage = firstError
            } else if !importedNames.isEmpty {
                alertTitle = "导入成功"
                alertMessage = "已导入：\(importedNames.joined(separator: "、"))"
            }

        case .failure(let error):
            alertTitle = "导入失败"
            alertMessage = error.localizedDescription
        }
    }
}

// MARK: - Anti-Snapback Rules

enum RelocProxyRuleFormat: String, CaseIterable, Identifiable {
    case surge
    case shadowrocket
    case loon
    case clash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .surge: return "Surge (.sgmodule)"
        case .shadowrocket: return "Shadowrocket (.module)"
        case .loon: return "Loon (.plugin)"
        case .clash: return "Clash / Stash / Quantumult X"
        }
    }

    var shortTitle: String {
        switch self {
        case .surge: return "Surge"
        case .shadowrocket: return "Shadowrocket"
        case .loon: return "Loon"
        case .clash: return "Clash / QX"
        }
    }

    var fileExtension: String {
        switch self {
        case .surge: return "sgmodule"
        case .shadowrocket: return "module"
        case .loon: return "plugin"
        case .clash: return "txt"
        }
    }

    var content: String {
        switch self {
        case .surge, .shadowrocket, .loon:
            return """
            #!name=Gnoix Reloc Anti-Snapback
            #!desc=Block Apple Wi-Fi/Cell location verification (gs-loc) to stabilize long-distance virtual GPS without breaking Apple Maps.

            [Rule]
            DOMAIN,gs-loc.apple.com,REJECT
            DOMAIN,gs-loc-cn.apple.com,REJECT
            """
        case .clash:
            return """
            # Gnoix Reloc Anti-Snapback（安全子集，保留 Apple 地图）
            # Clash / Stash / Mihomo:
            - DOMAIN,gs-loc.apple.com,REJECT
            - DOMAIN,gs-loc-cn.apple.com,REJECT

            # Quantumult X:
            host, gs-loc.apple.com, reject
            host, gs-loc-cn.apple.com, reject
            """
        }
    }

    func writeTemporaryFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GnoixRelocRules", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Gnoix_Reloc_AntiSnapback.\(fileExtension)")
        try Data(content.utf8).write(to: url, options: .atomic)
        return url
    }
}

struct RelocAntiSnapbackRulesView: View {
    @State private var selectedFormat: RelocProxyRuleFormat = .surge
    @State private var copied = false
    @State private var exportedURL: URL?
    @State private var showingShare = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Text("只拒绝 gs-loc.apple.com 与 gs-loc-cn.apple.com 两个定位复核域名，完全不影响 Apple 地图、地点搜索与导航。配置一次后，全球任意距离都能一键秒成功。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Section("规则格式") {
                Picker("格式", selection: $selectedFormat) {
                    ForEach(RelocProxyRuleFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                Text(selectedFormat.content)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .leftToRight)
            }

            Section {
                Button {
                    UIPasteboard.general.string = selectedFormat.content
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "一键复制规则", systemImage: copied ? "checkmark" : "doc.on.doc")
                }

                Button {
                    do {
                        exportedURL = try selectedFormat.writeTemporaryFile()
                        showingShare = true
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                } label: {
                    Label("导出模块文件（.\(selectedFormat.fileExtension)）", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("重要：1) 代理软件必须开启系统级接管（Surge 开启 include-all-networks = true，小火箭设置 → 隧道 → 开启「包含所有网络」），否则系统进程 locationd 会绕过代理直连 gs-loc-cn.apple.com；2) 若已开仍回弹，通常是 iOS 本地缓存了当前常用 Wi-Fi 的位置，在系统「设置」里彻底关闭 Wi-Fi 改用蜂窝流量即可大幅稳定。切勿泛屏蔽 ls.apple.com。")
            }
        }
        .navigationTitle("防回弹规则")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingShare) {
            if let exportedURL {
                RelocActivityShareSheet(items: [exportedURL])
            }
        }
        .alert("提示", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

struct RelocActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
