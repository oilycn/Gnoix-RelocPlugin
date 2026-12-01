import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import GnoixPluginKit

struct RelocRootView: View {
    @StateObject private var model = RelocViewModel()
    @State private var showingManualInput = false
    @State private var showingSettings = false
    @State private var showingAdvanced = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    searchCard

                    mapCard

                    alertBannerIfNeeded

                    actionCard

                    advancedSection
                }
                .padding(14)
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .overlay(alignment: .top) {
                if let toast = model.toastMessage {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: model.toastMessage)
            .navigationTitle("虚拟定位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: model.hasCredentials ? "key.fill" : "key.slash.fill")
                            .foregroundColor(model.hasCredentials ? .accentColor : .orange)
                    }
                }
            }
            .sheet(isPresented: $showingSettings, onDismiss: {
                model.refreshCredentials()
            }) {
                NavigationStack {
                    RelocSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("关闭") { showingSettings = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showingManualInput) {
                RelocManualCoordinateSheet(model: model) {
                    showingManualInput = false
                }
            }
            .onAppear { model.refreshCredentials() }
        }
    }

    // MARK: - Map

    private var mapCard: some View {
        ZStack {
            RelocMapPicker(
                coordinate: $model.targetWGS84,
                recenterTargetToken: model.recenterTargetToken,
                recenterUserToken: model.recenterUserToken,
                userFallbackWGS84: model.realCoordinate
            ) { coordinate in
                model.setTarget(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    fromMap: true
                )
            }
            .frame(height: 360)

            // 左上角极简状态胶囊
            VStack {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 8, height: 8)
                        Text(model.statusText)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    Spacer()
                }
                Spacer()
            }
            .padding(10)

            // 右下角：回到当前定位 / 回到目标位置
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Button {
                            model.recenterOnTarget()
                        } label: {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                        }
                        .accessibilityLabel("回到目标位置")

                        Button {
                            model.recenterOnUser()
                        } label: {
                            Image(systemName: "location.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.blue)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                        }
                        .accessibilityLabel("回到当前位置")
                    }
                }
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
    }

    private var statusDotColor: Color {
        if model.isRunning && model.coreLocationByAccessory { return .green }
        if model.isRunning { return .orange }
        return .secondary
    }

    // MARK: - Search

    private var searchCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    TextField("搜索地点或地址，或在地图点击选点", text: $model.searchQuery)
                        .font(.system(size: 14))
                        .submitLabel(.search)
                        .onSubmit { model.search() }
                    if !model.searchQuery.isEmpty {
                        Button {
                            model.searchQuery = ""
                            model.searchResults = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(UIColor.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if model.isSearching {
                    ProgressView()
                        .frame(width: 34, height: 34)
                }
            }

            if !model.searchResults.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.searchResults) { place in
                            Button {
                                model.select(place)
                                model.searchResults = []
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Text(place.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color(UIColor.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Contextual One-Tap Guidance

    @ViewBuilder
    private var alertBannerIfNeeded: some View {
        if !model.hasCredentials {
            guidanceCard(
                icon: "key.slash.fill",
                color: .orange,
                title: "需要先导入 MFi 凭据",
                message: "虚拟外设定位需要 certificate.p7b 与 identity.pk8，导入一次即可长期使用。"
            ) {
                Button("一键导入凭据") {
                    showingSettings = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        } else if model.isRunning && model.authenticated && !model.coreLocationByAccessory {
            if let distance = model.distanceToTarget, distance > 15_000 {
                guidanceCard(
                    icon: "exclamationmark.triangle.fill",
                    color: .red,
                    title: "目标距真实位置约 \(Int(distance / 1000)) km（远距离）",
                    message: "超过 15 km 时 iOS 会用附近 Wi-Fi 拉回真实位置。建议在代理工具屏蔽 Apple 定位域名，或在系统定位服务里关闭再打开一次（切回 App 会自动生效）。"
                ) {
                    HStack(spacing: 8) {
                        Button("应用内重试") {
                            model.sessionNudge()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("复制屏蔽规则") {
                            model.copyProxyRules()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("去定位服务") {
                            model.openSystemLocationServices()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            } else {
                guidanceCard(
                    icon: "arrow.triangle.2.circlepath",
                    color: .orange,
                    title: "正在等待系统切换为外设定位",
                    message: "可先点「应用内重试」；若系统缓存仍未刷新，点「去定位服务」开关一次再切回即可自动生效。"
                ) {
                    HStack(spacing: 8) {
                        Button("应用内重试") {
                            model.sessionNudge()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("去定位服务") {
                            model.openSystemLocationServices()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        } else if model.isRunning && model.authorizationStatus == .authorizedWhenInUse {
            guidanceCard(
                icon: "location.slash.fill",
                color: .orange,
                title: "后台定位需开启「始终」权限",
                message: "当前仅允许「使用 App 期间」，切到后台会被系统暂停定位。"
            ) {
                Button("去开启始终定位") {
                    model.openAppLocationSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        } else if let error = model.lastError {
            guidanceCard(
                icon: "exclamationmark.circle.fill",
                color: .orange,
                title: "提示",
                message: error
            ) {
                EmptyView()
            }
        }
    }

    private func guidanceCard<Actions: View>(
        icon: String,
        color: Color,
        title: String,
        message: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            Text(message)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Primary Action

    private var actionCard: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("目标坐标")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(model.coordinateText)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                }
                Spacer()
                Button("手动输入") { showingManualInput = true }
                    .font(.system(size: 12, weight: .medium))
            }

            HStack(spacing: 10) {
                Button {
                    if model.isRunning {
                        model.stop()
                    } else {
                        model.start()
                    }
                } label: {
                    Label(model.isRunning ? "停止并恢复真实定位" : "开始定位到这里",
                          systemImage: model.isRunning ? "stop.fill" : "location.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(model.isRunning ? .red : .blue)
                .disabled(!model.isRunning && !model.hasCredentials)

                if model.isRunning {
                    Button {
                        model.sessionNudge()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 46, height: 46)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("重新触发定位接管")
                }
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Collapsible Advanced / Debug Info

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showingAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    badge("链路", model.linkReady ? "已连接" : "未连接", color: model.linkReady ? .blue : .secondary)
                    badge("鉴权", model.authenticated ? "已通过" : "未通过", color: model.authenticated ? .green : .secondary)
                    badge("报文", "\(model.packetsAcknowledged)", color: .purple)
                    badge("来源", model.coreLocationByAccessory ? "外设" : "真实",
                          color: model.coreLocationByAccessory ? .green : .orange)
                }

                if model.isRunning {
                    Text("实测坐标：\(model.measuredCoordinateText)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                if let distance = model.distanceToTarget {
                    Text(String(format: "距真实位置：%.1f km", distance / 1000))
                        .font(.system(size: 11))
                        .foregroundColor(distance > 15_000 ? .orange : .secondary)
                }

                HStack {
                    Text("海拔")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Slider(value: Binding(
                        get: { model.altitude },
                        set: { model.updateAltitude($0) }
                    ), in: -100...8000, step: 1)
                    Text("\(Int(model.altitude)) m")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                if !model.logs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("协议日志")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        ForEach(Array(model.logs.suffix(12).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(line.hasPrefix("⚠️") ? .orange : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("高级参数与调试信息")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func badge(_ title: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 9.5, weight: .medium)).foregroundColor(.secondary)
            Text(value).font(.system(size: 10, weight: .bold)).foregroundColor(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
    }
}

private struct RelocManualCoordinateSheet: View {
    @ObservedObject var model: RelocViewModel
    let onClose: () -> Void
    @State private var lat = ""
    @State private var lon = ""
    @State private var alt = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("WGS-84 坐标") {
                    TextField("纬度", text: $lat).keyboardType(.numbersAndPunctuation)
                    TextField("经度", text: $lon).keyboardType(.numbersAndPunctuation)
                    TextField("海拔 (米)", text: $alt).keyboardType(.numbersAndPunctuation)
                }
                Section {
                    Text("地图选点会自动按中国大陆 GCJ-02 纠偏；手动输入请直接填 WGS-84。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("手动坐标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消", action: onClose)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("应用") {
                        if let la = Double(lat), let lo = Double(lon), (-90...90).contains(la), (-180...180).contains(lo) {
                            model.setTarget(latitude: la, longitude: lo, fromMap: false)
                            if let a = Double(alt) { model.updateAltitude(a) }
                            model.recenterOnTarget()
                        }
                        onClose()
                    }
                }
            }
            .onAppear {
                lat = String(format: "%.6f", model.targetWGS84.latitude)
                lon = String(format: "%.6f", model.targetWGS84.longitude)
                alt = String(format: "%.0f", model.altitude)
            }
        }
    }
}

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
                Text("支持在文件选择器中同时选中 certificate.p7b 与 identity.pk8 一次性导入，或分别导入；也可放入 Documents/Reloc/MFi/。")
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

            Section {
                Text("1. 开始定位后若系统位置未立即变化，可先点击界面上的「应用内重试」；仍未生效时点「去定位服务」开关一次再切回即可自动生效。\n2. 远距离（>15 km）定位建议只屏蔽 gs-loc.apple.com 与 gs-loc-cn.apple.com，不要屏蔽 ls.apple.com。\n3. 本插件仅用于开发调试，请遵守当地法律法规与目标服务条款。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } header: {
                Text("使用提示")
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
                    firstError = "未识别到 .p7b 或 .pk8 文件（请确保文件名含 .p7b / .pk8，或使用下方「单独导入」）。"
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
