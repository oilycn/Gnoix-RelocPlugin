import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import GnoixPluginKit

struct RelocRootView: View {
    @StateObject private var model = RelocViewModel()
    @State private var showingManualInput = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusCard

                    RelocMapPicker(coordinate: $model.targetWGS84) { coordinate in
                        model.setTarget(
                            latitude: coordinate.latitude,
                            longitude: coordinate.longitude,
                            fromMap: true
                        )
                    }
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
                    )

                    searchCard

                    targetCard

                    actionButtons

                    if !model.logs.isEmpty {
                        logCard
                    }
                }
                .padding(16)
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("虚拟定位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: model.hasCredentials ? "key.fill" : "key.slash.fill")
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(model.authenticated ? Color.green : (model.isRunning ? Color.orange : Color.secondary))
                    .frame(width: 8, height: 8)
                Text(model.statusText)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(model.isRunning ? "运行中" : "已停止")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(model.isRunning ? .orange : .secondary)
            }

            HStack(spacing: 8) {
                badge("链路", model.linkReady ? "已连接" : "未连接", color: model.linkReady ? .blue : .secondary)
                badge("鉴权", model.authenticated ? "已通过" : "未通过", color: model.authenticated ? .green : .secondary)
                badge("报文", "\(model.packetsAcknowledged)", color: .purple)
                badge("实测", model.coreLocationByAccessory ? "外设" : "真实",
                      color: model.coreLocationByAccessory ? .green : .orange)
            }

            if model.isRunning {
                Text("实测坐标：\(model.measuredCoordinateText)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            if model.isRunning, let distance = model.distanceToTarget {
                Text(String(format: "距真实位置：%.1f km%@",
                            distance / 1000,
                            distance > 15_000 ? "（超过 15 km，会被系统筛查回弹）" : ""))
                    .font(.system(size: 10))
                    .foregroundColor(distance > 15_000 ? .orange : .secondary)
            }

            // 报文已送达但系统尚未采纳外设定位：给出明确操作指引
            if model.isRunning && model.authenticated && !model.coreLocationByAccessory {
                if let distance = model.distanceToTarget, distance > 15_000 {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("目标距真实位置约 \(Int(distance / 1000)) km，超过系统 15 km 筛查阈值。iOS 会用附近 Wi-Fi/基站把定位拉回真实位置。请：① 开飞行模式，并在「设置 → 无线局域网」里彻底关闭 Wi-Fi；或在代理工具中 REJECT gs-loc.apple.com 与 gs-loc-cn.apple.com。② 再把定位服务总开关关闭 15~30 秒后重新打开。")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                        Text("虚拟外设已鉴权，但系统仍在用真实定位。请到 设置 → 隐私与安全性 → 定位服务，关闭后等待 7~15 秒再打开，然后回到本页点一次刷新。")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if model.isRunning && model.authorizationStatus == .authorizedWhenInUse {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "location.slash.fill")
                    Text("定位权限当前是「使用 App 期间」，切到后台后系统会停掉外设定位。请到 设置 → 隐私与安全性 → 定位服务 → Gnoix，改为「始终」并打开「精确位置」。")
                }
                .font(.system(size: 11))
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let error = model.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.hasCredentials {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("未导入 MFi 凭据，无法启动。点击右上角钥匙进入凭据设置。")
                }
                .font(.system(size: 11))
                .foregroundColor(.orange)
            }
        }
        .padding(14)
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

    private var searchCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("搜索地点或地址", text: $model.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.search() }
                Button {
                    model.search()
                } label: {
                    if model.isSearching {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isSearching || model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                                    Text(place.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Text(place.subtitle).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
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
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("目标坐标 (WGS-84)")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("手动输入") { showingManualInput = true }
                    .font(.system(size: 11, weight: .medium))
            }

            Text(model.coordinateText)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(.primary)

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
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                if model.isRunning {
                    model.stop()
                } else {
                    model.start()
                }
            } label: {
                Label(model.isRunning ? "停止并恢复" : "开始定位", systemImage: model.isRunning ? "stop.fill" : "location.fill")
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
            }
        }
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("协议日志")
                .font(.system(size: 12, weight: .semibold))
            ForEach(Array(model.logs.suffix(12).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(line.hasPrefix("⚠️") ? .orange : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
    @State private var status = RelocCredentialStore.shared.statusText
    @State private var importing: RelocCredentialStore.CredentialKind?
    @State private var alert: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: RelocCredentialStore.shared.hasCredentials ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(RelocCredentialStore.shared.hasCredentials ? .green : .orange)
                    Text(status)
                }
                Button("导入 certificate.p7b") { importing = .certificate }
                Button("导入 identity.pk8") { importing = .identity }
            } header: {
                Text("MFi-v3 凭据")
            } footer: {
                Text("Reloc 通过 CoreAccessories 虚拟外设注入 NMEA，需要 Apple 签发的 MFi-v3 证书与私钥。插件本身不包含凭据。\n\n可放入 Documents/Reloc/MFi/ 或在此导入。")
            }

            Section("当前路径") {
                if let cert = RelocCredentialStore.shared.certificateURL {
                    Text(cert.path).font(.system(size: 10, design: .monospaced))
                }
                if let key = RelocCredentialStore.shared.identityURL {
                    Text(key.path).font(.system(size: 10, design: .monospaced))
                }
            }

            Section {
                Text("1. 开始定位后，如果系统位置没有立即变化，进入系统设置 → 隐私与安全性 → 定位服务，关闭再打开一次。\n2. 远距离（>15 km）定位建议只屏蔽 gs-loc.apple.com 与 gs-loc-cn.apple.com，不要屏蔽 ls.apple.com。\n3. 本插件仅用于开发调试，请遵守当地法律法规与目标服务条款。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } header: {
                Text("使用提示")
            }
        }
        .navigationTitle("定位凭据")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: Binding(
                get: { importing != nil },
                set: { if !$0 { importing = nil } }
            ),
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: false
        ) { result in
            guard let kind = importing else { return }
            importing = nil
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    _ = try RelocCredentialStore.shared.importFile(from: url, kind: kind)
                    status = RelocCredentialStore.shared.statusText
                } catch {
                    alert = error.localizedDescription
                }
            case .failure(let error):
                alert = error.localizedDescription
            }
        }
        .alert("操作失败", isPresented: Binding(
            get: { alert != nil },
            set: { if !$0 { alert = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alert ?? "")
        }
        .onAppear { status = RelocCredentialStore.shared.statusText }
    }
}
