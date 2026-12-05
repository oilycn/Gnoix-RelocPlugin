import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import GnoixPluginKit

struct RelocRootView: View {
    @ObservedObject private var model = RelocViewModel.shared
    @State private var showingLibrary = false
    @State private var showingSettings = false
    @State private var showingRouteOptions = false
    @State private var showingFarDistance = false
    @State private var showingSearchResults = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            // 1. 全屏沉浸式地图底图
            RelocMapPicker(
                coordinate: $model.targetWGS84,
                mapStyle: model.mapStyle,
                isRunning: model.isRunning,
                isAccessoryLocked: model.coreLocationByAccessory,
                routePoints: model.controlMode == .route ? model.routePoints : [],
                routeWaypoints: model.controlMode == .route ? model.routeWaypoints : [],
                isFreehandDrawing: model.controlMode == .route && model.isFreehandDrawingActive && !model.isRunning,
                recenterTargetToken: model.recenterTargetToken,
                recenterUserToken: model.recenterUserToken,
                fitRouteToken: model.fitRouteToken,
                userFallbackWGS84: model.realCoordinate,
                onPick: { coord in
                    searchFocused = false
                    showingSearchResults = false
                    model.handleMapTap(coord)
                },
                onFreehandStroke: { coords in
                    model.applyFreehandStroke(coords)
                }
            )
            .ignoresSafeArea()

            // 2. 前景悬浮层
            VStack(spacing: 0) {
                topFloatingHeader
                    .padding(.horizontal, 12)
                    .padding(.top, 6)

                if showingSearchResults && !model.searchResults.isEmpty {
                    searchResultsDropdown
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }

                Spacer(minLength: 8)

                // 中下部：左侧摇杆 + 右侧地图快捷按钮
                HStack(alignment: .bottom) {
                    if model.isJoystickActive {
                        RelocJoystickPad(
                            headingDegrees: model.joystickProgress?.headingDegrees ?? 0,
                            isMoving: model.joystickProgress?.isMoving ?? false,
                            isCruiseLocked: model.joystickCruiseLocked,
                            isWaitingForLock: model.joystickProgress?.isWaitingForStartLock ?? true
                        ) { magnitude, heading in
                            model.updateJoystickInput(magnitude: magnitude, headingDegrees: heading)
                        }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }

                    Spacer()

                    mapToolButtons
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                // 3. 底部悬浮毛玻璃控制卡
                bottomControlDeck
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            .overlay(alignment: .top) { toastOverlay }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: model.isRunning)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: model.controlMode)
        .animation(.easeInOut(duration: 0.2), value: model.takeoverPhase)
        .sheet(isPresented: $showingLibrary) {
            RelocLibrarySheet(model: model)
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            model.refreshCredentials()
            model.refreshAntiSnapbackStatus()
        }) {
            RelocUnifiedSettingsSheet(model: model)
        }
        .sheet(isPresented: $showingRouteOptions) {
            RelocRouteOptionsSheet(model: model)
        }
        .sheet(isPresented: $showingFarDistance) {
            RelocFarDistanceSheet(model: model)
        }
        .onAppear {
            model.refreshCredentials()
            model.refreshAntiSnapbackStatus()
        }
    }

    // MARK: - Top Floating Header

    private var topFloatingHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // 毛玻璃搜索胶囊（支持地点搜索 & 直接粘贴经纬度）
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.secondary)

                    TextField("搜索地点或粘贴坐标", text: $model.searchQuery)
                        .font(.system(size: 14))
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .onSubmit { performSearch() }
                        .onChange(of: model.searchQuery) { _ in
                            if showingSearchResults { showingSearchResults = false }
                        }

                    if model.isSearching {
                        ProgressView()
                            .scaleEffect(0.75)
                    } else if !model.searchQuery.isEmpty {
                        Button {
                            model.searchQuery = ""
                            model.searchResults = []
                            showingSearchResults = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)

                // 收藏与路线库按钮
                Button {
                    searchFocused = false
                    showingLibrary = true
                } label: {
                    Image(systemName: "star.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.orange)
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                }
                .accessibilityLabel("地点与路线库")

                // 统一设置按钮（缺凭据时显示橙色角标）
                Button {
                    searchFocused = false
                    showingSettings = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(width: 42, height: 42)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)

                        if !model.hasCredentials {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .offset(x: -1, y: 1)
                        }
                    }
                }
                .accessibilityLabel("定位设置")
            }

            // 状态胶囊行
            HStack(spacing: 8) {
                statusPill

                if model.antiSnapbackStatus == .blocked {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.green)
                        Text("防回弹已生效")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.green.opacity(0.25), lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                }

                Spacer()
            }
        }
    }

    private var statusPill: some View {
        Button {
            if model.isRunning {
                showingSettings = true
            }
        } label: {
            HStack(spacing: 6) {
                if model.takeoverPhase.isTakingOver {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 12, height: 12)
                } else {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                }

                Text(statusPillText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(statusDotColor.opacity(0.28), lineWidth: 0.7))
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private var statusPillText: String {
        if model.controlMode == .route && model.isFreehandDrawingActive && !model.isRunning {
            return "手绘模式：直接拖动绘制轨迹"
        }
        if model.isPlanningRoute {
            return "正在规划贴路轨迹…"
        }
        if model.isRunning {
            return model.statusText
        }
        return model.targetPlaceName.isEmpty ? "点击地图选点" : model.targetPlaceName
    }

    private var statusDotColor: Color {
        if model.controlMode == .route && model.isFreehandDrawingActive && !model.isRunning { return .blue }
        if model.isRunning && model.coreLocationByAccessory { return .green }
        if model.isRunning { return .orange }
        return .blue
    }

    // MARK: - Search Results Dropdown

    private var searchResultsDropdown: some View {
        VStack(spacing: 0) {
            ForEach(model.searchResults.prefix(6)) { place in
                Button {
                    model.select(place)
                    showingSearchResults = false
                    searchFocused = false
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            if !place.subtitle.isEmpty {
                                Text(place.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 40)
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
    }

    private func performSearch() {
        searchFocused = false
        showingSearchResults = true
        model.search()
    }

    // MARK: - Right-Side Floating Map Buttons

    private var mapToolButtons: some View {
        VStack(spacing: 8) {
            floatingMapButton(
                systemImage: model.mapStyle.systemImage,
                color: .primary,
                label: "切换地图样式"
            ) {
                model.cycleMapStyle()
            }

            floatingMapButton(
                systemImage: model.isCurrentTargetFavorited ? "star.fill" : "star",
                color: model.isCurrentTargetFavorited ? .orange : .primary,
                label: model.isCurrentTargetFavorited ? "取消收藏" : "收藏当前地点"
            ) {
                model.toggleFavoriteCurrentTarget()
            }

            floatingMapButton(
                systemImage: "mappin.and.ellipse",
                color: .primary,
                label: "回到目标位置"
            ) {
                model.recenterOnTarget()
            }

            floatingMapButton(
                systemImage: "location.fill",
                color: .blue,
                label: "回到当前位置"
            ) {
                model.recenterOnUser()
            }
        }
    }

    private func floatingMapButton(
        systemImage: String,
        color: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .accessibilityLabel(label)
    }

    // MARK: - Bottom Floating Control Deck

    private var bottomControlDeck: some View {
        VStack(spacing: 10) {
            // 仅在真正需要用户介入时显示的紧凑提示条
            if let prompt = inlinePrompt {
                HStack(spacing: 8) {
                    Image(systemName: prompt.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(prompt.color)
                    Text(prompt.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if let actionTitle = prompt.actionTitle, let action = prompt.action {
                        Button(actionTitle, action: action)
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(.borderedProminent)
                            .tint(prompt.color)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(prompt.color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // 模式切换栏（未运行时可自由切换 定点 / 轨迹 / 摇杆）
            if !model.isRunning {
                modePillBar
            }

            // 模式专属内容区
            switch model.controlMode {
            case .fixed:
                fixedInfoStrip
            case .route:
                if model.isRouteActive {
                    routeLiveTelemetryStrip
                } else {
                    routeSetupStrip
                }
            case .joystick:
                joystickControlStrip
            }

            // 主操作按钮行
            primaryActionRow
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
    }

    // MARK: Mode Pill Bar

    private var modePillBar: some View {
        HStack(spacing: 6) {
            ForEach(LocationControlMode.allCases) { mode in
                let selected = model.controlMode == mode
                Button {
                    model.setControlMode(mode)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(mode.title)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    }
                    .foregroundColor(selected ? .white : .primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(
                        Group {
                            if selected {
                                LinearGradient(
                                    colors: [Color.blue, Color.indigo],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            } else {
                                Color.primary.opacity(0.06)
                            }
                        }
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Fixed Mode Strip

    private var fixedInfoStrip: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.targetPlaceName.isEmpty ? "已选坐标" : model.targetPlaceName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(model.coordinateText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 6)

            if let dist = model.distanceToTarget {
                HStack(spacing: 4) {
                    if dist > 15_000 && dist <= 80_000 && model.smartRelayEnabled && model.antiSnapbackStatus != .blocked {
                        Image(systemName: "bolt.horizontal.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.blue)
                    }
                    Text(distanceText(dist))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(distanceBadgeColor(dist))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(distanceBadgeColor(dist).opacity(0.12))
                .clipShape(Capsule())
            }
        }
    }

    private func distanceBadgeColor(_ dist: CLLocationDistance) -> Color {
        if dist <= 15_000 || model.antiSnapbackStatus == .blocked { return .secondary }
        if dist <= 80_000 && model.smartRelayEnabled { return .blue }
        return .orange
    }

    // MARK: Route Setup Strip (Idle)

    private var routeSetupStrip: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                // 贴路 / 手绘 切换
                HStack(spacing: 4) {
                    routeCreationChip(.road)
                    routeCreationChip(.freehand)
                }

                Spacer(minLength: 4)

                // 距离显示
                if model.canStartRoute {
                    Text(RouteGeometry.formatDistance(model.routeTotalDistanceMeters))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.blue.opacity(0.12))
                        .clipShape(Capsule())
                }

                // 快捷操作按钮
                if !model.routeWaypoints.isEmpty || !model.routePoints.isEmpty {
                    Button {
                        model.undoRouteWaypoint()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    if model.canStartRoute {
                        Button {
                            model.reverseRoute()
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.07))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        model.clearRoute()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.red)
                            .frame(width: 28, height: 28)
                            .background(Color.red.opacity(0.10))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // 底部一行：运动预设 + 循环模式 + 参数按钮
            HStack(spacing: 6) {
                Menu {
                    ForEach(RouteTransportPreset.allCases) { preset in
                        Button {
                            model.routePreset = preset
                        } label: {
                            Label(preset.title, systemImage: preset.systemImage)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.routePreset.systemImage)
                        Text(model.routePreset.title)
                        Text("·")
                        Text(RouteGeometry.formatSpeedKmh(model.routeSpeedMps))
                            .font(.system(size: 11, design: .monospaced))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }

                Menu {
                    ForEach(RouteLoopMode.allCases) { loop in
                        Button {
                            model.routeLoopMode = loop
                        } label: {
                            Label(loop.title, systemImage: loop.systemImage)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.routeLoopMode.systemImage)
                        Text(model.routeLoopMode.title)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }

                Spacer(minLength: 0)

                Button {
                    showingRouteOptions = true
                } label: {
                    Label("参数", systemImage: "tune")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.blue.opacity(0.10))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if !model.canStartRoute {
                Text(model.routeCreationMode == .freehand
                     ? "用手指在地图上直接画出轨迹（画回起点自动闭环）"
                     : "点击地图依次添加起点与终点，自动沿真实道路规划")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func routeCreationChip(_ mode: RouteCreationMode) -> some View {
        let active = model.routeCreationMode == mode
        return Button {
            model.setRouteCreationMode(mode)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(mode.title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(active ? .blue : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? Color.blue.opacity(0.14) : Color.primary.opacity(0.06))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Route Live Telemetry Strip (Running)

    private var routeLiveTelemetryStrip: some View {
        VStack(spacing: 8) {
            if let p = model.trajectoryProgress {
                ProgressView(value: p.progress)
                    .tint(p.isCompleted ? .green : .blue)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(RouteGeometry.formatDistance(p.cumulativeTraveledMeters))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                            Text("/ \(RouteGeometry.formatDistance(p.targetTotalDistanceMeters ?? p.totalDistanceMeters))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                            if p.lapCount > 1 || p.targetLaps != nil {
                                Text("第\(p.lapCount)圈")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.indigo)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.indigo.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                        }
                        HStack(spacing: 8) {
                            Text(RouteGeometry.formatSpeedKmh(p.currentSpeedMps))
                            if let pace = RouteGeometry.formatPacePerKm(p.currentSpeedMps), model.routePreset.usesPaceControl {
                                Text("· \(pace)")
                            }
                            if p.isWaitingForStartLock {
                                Text("· 等待锁点")
                                    .foregroundColor(.orange)
                            } else if p.isBriefStopping {
                                Text("· 红绿灯短停")
                                    .foregroundColor(.orange)
                            } else if !p.isCompleted && p.currentSpeedMps > 0.2 {
                                let rem = max(0, (p.targetTotalDistanceMeters ?? p.totalDistanceMeters) - p.cumulativeTraveledMeters)
                                Text("· 剩 \(RouteGeometry.formatETA(seconds: rem / p.currentSpeedMps))")
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                    }

                    Spacer(minLength: 4)

                    // 实时调速
                    HStack(spacing: 6) {
                        Button {
                            model.setRouteSpeedKmh(model.routeSpeedKmh - model.routePreset.speedStepKmh)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.secondary)
                        }
                        Button {
                            model.setRouteSpeedKmh(model.routeSpeedKmh + model.routePreset.speedStepKmh)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.blue)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Joystick Control Strip

    private var joystickControlStrip: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(RouteTransportPreset.allCases) { preset in
                    Button {
                        model.setJoystickPreset(preset)
                    } label: {
                        Label(preset.title, systemImage: preset.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.joystickPreset.systemImage)
                    Text(model.joystickPreset.title)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    model.setJoystickSpeedKmh(model.joystickSpeedKmh - model.joystickPreset.speedStepKmh)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(.secondary)
                }

                Text(String(format: "%.1f km/h", model.joystickSpeedKmh))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .frame(minWidth: 62)

                Button {
                    model.setJoystickSpeedKmh(model.joystickSpeedKmh + model.joystickPreset.speedStepKmh)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(.blue)
                }
            }
            .buttonStyle(.plain)

            if model.isJoystickActive {
                Button {
                    model.toggleJoystickCruiseLock()
                } label: {
                    Image(systemName: model.joystickCruiseLocked ? "location.north.circle.fill" : "location.north.circle")
                        .font(.system(size: 21))
                        .foregroundColor(model.joystickCruiseLocked ? .green : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.joystickCruiseLocked ? "解除巡航锁定" : "锁定方向巡航")
            }
        }
    }

    // MARK: Primary Action Row

    private var primaryActionRow: some View {
        HStack(spacing: 8) {
            if model.isRouteActive {
                Button {
                    model.toggleTrajectoryPause()
                } label: {
                    Image(systemName: model.isTrajectoryPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.primary)
                        .frame(width: 50, height: 48)
                        .background(Color.primary.opacity(0.09))
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isTrajectoryPaused ? "继续轨迹" : "暂停轨迹")
            }

            Button {
                if model.isRunning {
                    model.stop()
                } else {
                    model.start()
                }
            } label: {
                HStack(spacing: 8) {
                    if model.takeoverPhase.isTakingOver {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: primaryActionIcon)
                            .font(.system(size: 15, weight: .bold))
                    }
                    Text(primaryActionTitle)
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(primaryActionBackground)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: (model.isRunning ? Color.red : Color.blue).opacity(0.28), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(!model.isRunning && (!model.hasCredentials || (model.controlMode == .route && !model.canStartRoute)))
            .opacity((!model.isRunning && (!model.hasCredentials || (model.controlMode == .route && !model.canStartRoute))) ? 0.5 : 1.0)
        }
    }

    private var primaryActionIcon: String {
        if model.isRunning { return "stop.fill" }
        switch model.controlMode {
        case .fixed: return "location.fill"
        case .route: return "play.fill"
        case .joystick: return "gamecontroller.fill"
        }
    }

    private var primaryActionTitle: String {
        if model.isRunning {
            return "停止并恢复真实定位"
        }
        switch model.controlMode {
        case .fixed: return "一键开始定位"
        case .route: return model.canStartRoute ? "开始轨迹模拟" : "请先规划轨迹"
        case .joystick: return "开始摇杆漫游"
        }
    }

    private var primaryActionBackground: some View {
        Group {
            if model.isRunning {
                LinearGradient(
                    colors: [Color.red, Color(red: 0.85, green: 0.16, blue: 0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                LinearGradient(
                    colors: [Color.blue, Color.indigo],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    // MARK: Non-Intrusive Inline Prompt

    private struct InlinePrompt {
        let icon: String
        let color: Color
        let text: String
        let actionTitle: String?
        let action: (() -> Void)?
    }

    private var inlinePrompt: InlinePrompt? {
        if !model.hasCredentials {
            return InlinePrompt(
                icon: "key.slash.fill",
                color: .orange,
                text: "尚未导入 MFi 凭据，导入后即可一键定位",
                actionTitle: "去导入"
            ) {
                showingSettings = true
            }
        }
        if model.isRunning && model.takeoverPhase == .needsFarDistanceHelp {
            return InlinePrompt(
                icon: "location.slash.fill",
                color: .orange,
                text: "超过 15 km：去系统设置关一次「定位服务」，自动刷新后直接重开即生效",
                actionTitle: "说明"
            ) {
                showingFarDistance = true
            }
        }
        if model.isRunning && model.authorizationStatus == .authorizedWhenInUse {
            return InlinePrompt(
                icon: "location.slash.fill",
                color: .orange,
                text: "锁屏/后台持续定位需要「始终」定位权限",
                actionTitle: "去开启"
            ) {
                model.openAppLocationSettings()
            }
        }
        if let error = model.lastError {
            return InlinePrompt(icon: "exclamationmark.circle.fill", color: .red, text: error, actionTitle: nil, action: nil)
        }
        return nil
    }

    // MARK: Toast

    @ViewBuilder
    private var toastOverlay: some View {
        if let toast = model.toastMessage {
            Text(toast)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.82))
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                .padding(.top, 58)
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.2), value: model.toastMessage)
        }
    }

    private func distanceText(_ meters: CLLocationDistance) -> String {
        meters < 1000
            ? "\(Int(meters.rounded())) m"
            : String(format: "%.1f km", meters / 1000)
    }
}

// MARK: - 360° Glass Joystick Pad

struct RelocJoystickPad: View {
    private struct DragVectorState: Equatable {
        var isDragging = false
        var offset: CGSize = .zero
        var headingDegrees: Double?
    }

    let headingDegrees: Double
    let isMoving: Bool
    let isCruiseLocked: Bool
    let isWaitingForLock: Bool
    let onVectorChange: (_ magnitude: Double, _ headingDegrees: Double?) -> Void

    @GestureState private var dragState = DragVectorState()

    private let outerDiameter: CGFloat = 134
    private let knobDiameter: CGFloat = 48
    private var maxRadius: CGFloat { (outerDiameter - knobDiameter) * 0.5 }
    private var activeHeadingDegrees: Double { dragState.headingDegrees ?? headingDegrees }
    private var accent: Color { .blue }
    private var lockedColor: Color { .green }

    var body: some View {
        ZStack {
            Circle()
                .fill(.regularMaterial)
                .frame(width: outerDiameter, height: outerDiameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isCruiseLocked
                                ? lockedColor.opacity(0.8)
                                : (dragState.isDragging ? accent.opacity(0.65) : Color.white.opacity(0.32)),
                            lineWidth: isCruiseLocked || dragState.isDragging ? 2.0 : 0.9
                        )
                )
                .shadow(color: .black.opacity(0.20), radius: 14, y: 5)

            Circle()
                .strokeBorder(Color.secondary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: outerDiameter * 0.56, height: outerDiameter * 0.56)

            if dragState.isDragging || isCruiseLocked || isMoving {
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(isCruiseLocked ? lockedColor : accent)
                    .offset(y: -(outerDiameter * 0.5 - 8))
                    .rotationEffect(.degrees(activeHeadingDegrees))
            }

            Text("N")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(Color.secondary.opacity(0.85))
                .offset(y: -(outerDiameter * 0.36))
            Text("S")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(Color.secondary.opacity(0.65))
                .offset(y: outerDiameter * 0.36)
            Text("W")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(Color.secondary.opacity(0.65))
                .offset(x: -(outerDiameter * 0.36))
            Text("E")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(Color.secondary.opacity(0.65))
                .offset(x: outerDiameter * 0.36)

            Circle()
                .fill(
                    LinearGradient(
                        colors: isCruiseLocked
                            ? [lockedColor, Color(red: 0.08, green: 0.62, blue: 0.42)]
                            : [accent, Color.indigo],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: knobDiameter, height: knobDiameter)
                .overlay(
                    Image(systemName: isCruiseLocked ? "location.north.fill" : "safari.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .rotationEffect(.degrees(isCruiseLocked ? activeHeadingDegrees : 0))
                )
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.2)
                )
                .shadow(color: (isCruiseLocked ? lockedColor : accent).opacity(0.38), radius: 8, y: 3)
                .offset(dragState.offset)
                .animation(
                    dragState.isDragging ? nil : .spring(response: 0.24, dampingFraction: 0.72),
                    value: dragState.offset
                )
                .opacity(isWaitingForLock ? 0.55 : 1.0)
        }
        .contentShape(Circle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .updating($dragState) { value, state, _ in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let dist = hypot(dx, dy)
                    let clampedDist = min(maxRadius, dist)
                    let angleRad = atan2(dx, -dy)
                    let clampedX = sin(angleRad) * clampedDist
                    let clampedY = -cos(angleRad) * clampedDist
                    let magnitude = Double(clampedDist / max(1, maxRadius))
                    let headingDeg = ((angleRad * 180.0 / .pi) + 360.0).truncatingRemainder(dividingBy: 360.0)
                    state = DragVectorState(
                        isDragging: true,
                        offset: CGSize(width: clampedX, height: clampedY),
                        headingDegrees: magnitude > 0.04 ? headingDeg : nil
                    )
                }
                .onChanged { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let clampedDist = min(maxRadius, hypot(dx, dy))
                    let angleRad = atan2(dx, -dy)
                    let magnitude = Double(clampedDist / max(1, maxRadius))
                    let headingDeg = ((angleRad * 180.0 / .pi) + 360.0).truncatingRemainder(dividingBy: 360.0)
                    onVectorChange(magnitude, magnitude > 0.04 ? headingDeg : nil)
                }
        )
        .onChange(of: dragState.isDragging) { dragging in
            if dragging {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                onVectorChange(0.0, nil)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
