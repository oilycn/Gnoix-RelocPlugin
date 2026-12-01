import CoreLocation
import Foundation
import MapKit
import SwiftUI
import UIKit

struct RelocPlace: Identifiable {
    let id = UUID()
    let name: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D
}

@MainActor
final class RelocViewModel: NSObject, ObservableObject {
    @Published var targetWGS84 = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)
    @Published var altitude: Double = 10
    @Published var isRunning = false
    @Published var linkReady = false
    @Published var authenticated = false
    @Published var packetsAcknowledged = 0
    @Published var statusText = "未启动"
    @Published var lastError: String?
    @Published var logs: [String] = []
    @Published var searchQuery = ""
    @Published var searchResults: [RelocPlace] = []
    @Published var isSearching = false
    @Published var credentialStatus = RelocCredentialStore.shared.statusText
    @Published var hasCredentials = RelocCredentialStore.shared.hasCredentials
    /// CoreLocation 是否已经以「外设 GPS」身份返回坐标（true 才代表系统真正采纳了注入）
    @Published var coreLocationByAccessory = false
    /// 最近一次 CoreLocation 实测坐标（用于判断是否还停留在真实位置）
    @Published var measuredCoordinateText: String = "--"
    /// 系统返回的真实坐标（未被外设接管时）
    @Published var realCoordinate: CLLocationCoordinate2D?
    /// 目标点与真实位置的距离（米）
    @Published var distanceToTarget: CLLocationDistance?
    /// 当前定位权限（when_in_use 在后台会被系统停掉外设订阅）
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    /// 地图居中到目标点的触发计数器
    @Published var recenterTargetToken = 0
    /// 地图居中到当前位置的触发计数器
    @Published var recenterUserToken = 0
    /// 轻提示文案（例如“已复制代理规则”）
    @Published var toastMessage: String?

    private var session: AccessoryLocationSession?
    private var keepAlive: BackgroundKeepAlive?
    private var activeSearch: MKLocalSearch?
    private var lastNudgeAt: TimeInterval = 0
    private var subscriptionActivated = false
    private let userLocator = CLLocationManager()
    private var pendingUserCenter = false

    private let targetLatKey = "gnoix.reloc.target.lat"
    private let targetLonKey = "gnoix.reloc.target.lon"
    private let targetAltKey = "gnoix.reloc.target.alt"

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        let lat = defaults.object(forKey: targetLatKey) as? Double
        let lon = defaults.object(forKey: targetLonKey) as? Double
        if let lat, let lon {
            targetWGS84 = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        if defaults.object(forKey: targetAltKey) != nil {
            altitude = defaults.double(forKey: targetAltKey)
        }
        userLocator.delegate = self
        userLocator.desiredAccuracy = kCLLocationAccuracyHundredMeters
        authorizationStatus = userLocator.authorizationStatus
    }

    var coordinateText: String {
        String(format: "%.6f, %.6f", targetWGS84.latitude, targetWGS84.longitude)
    }

    func refreshCredentials() {
        credentialStatus = RelocCredentialStore.shared.statusText
        hasCredentials = RelocCredentialStore.shared.hasCredentials
        authorizationStatus = keepAlive?.authorizationStatus ?? userLocator.authorizationStatus
    }

    func showToast(_ message: String) {
        toastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }

    func recenterOnTarget() {
        recenterTargetToken += 1
    }

    func recenterOnUser() {
        let status = userLocator.authorizationStatus
        authorizationStatus = status
        if status == .notDetermined {
            pendingUserCenter = true
            userLocator.requestWhenInUseAuthorization()
            return
        }
        if status == .denied || status == .restricted {
            showToast("请先开启定位权限")
            openAppLocationSettings()
            return
        }
        if let loc = userLocator.location, realCoordinate == nil {
            realCoordinate = loc.coordinate
            recalculateDistance()
        }
        recenterUserToken += 1
        // 若未在运行虚拟定位，顺便触发一次单次定位确保蓝点最新
        if !isRunning {
            pendingUserCenter = true
            userLocator.requestLocation()
        }
    }

    func openAppLocationSettings() {
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.OpenAppSettings")
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func openSystemLocationServices() {
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.OpenLocationServices")
        let candidates = [
            "App-Prefs:Privacy&path=LOCATION",
            "App-prefs:root=Privacy&path=LOCATION",
            UIApplication.openSettingsURLString
        ]
        openFirstSupportedURL(candidates, index: 0)
    }

    private func openFirstSupportedURL(_ list: [String], index: Int) {
        guard index < list.count, let url = URL(string: list[index]) else { return }
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            if !success {
                Task { @MainActor in
                    self?.openFirstSupportedURL(list, index: index + 1)
                }
            }
        }
    }

    func copyProxyRules() {
        let rules = """
        DOMAIN,gs-loc.apple.com,REJECT
        DOMAIN,gs-loc-cn.apple.com,REJECT
        """
        UIPasteboard.general.string = rules
        showToast("已复制远距离屏蔽规则")
    }

    func setTarget(latitude: Double, longitude: Double, fromMap: Bool) {
        var wgs = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        if fromMap {
            // MapKit 在中国大陆返回 GCJ-02；注入给系统外设必须是 WGS-84。
            if CoordinateTransform.isInMainlandChina(lat: latitude, lon: longitude) {
                wgs = CoordinateTransform.gcj02ToWGS84(lat: latitude, lon: longitude)
            }
        }
        targetWGS84 = wgs
        persistTarget()
        recalculateDistance()
        if isRunning {
            session?.locationBox.set(currentTargetLocation())
            session?.notifyLocationUpdated()
        }
    }

    func updateAltitude(_ value: Double) {
        altitude = value
        persistTarget()
        if isRunning {
            session?.locationBox.set(currentTargetLocation())
        }
    }

    private func currentTargetLocation() -> TargetLocation {
        TargetLocation(
            latitude: targetWGS84.latitude,
            longitude: targetWGS84.longitude,
            altitude: altitude
        )
    }

    private func persistTarget() {
        let defaults = UserDefaults.standard
        defaults.set(targetWGS84.latitude, forKey: targetLatKey)
        defaults.set(targetWGS84.longitude, forKey: targetLonKey)
        defaults.set(altitude, forKey: targetAltKey)
    }

    private func activateSubscriptionOnce() {
        guard isRunning, !subscriptionActivated else { return }
        subscriptionActivated = true
        keepAlive?.activateLocationSubscription(forceRestart: true)
    }

    func start() {
        guard !isRunning else { return }
        refreshCredentials()
        guard let signer = RelocCredentialStore.shared.loadSigner() else {
            lastError = "未找到有效的 MFi 凭据。请点击右上角钥匙导入 certificate.p7b 与 identity.pk8。"
            statusText = "无法启动：缺少 MFi 凭据"
            return
        }

        lastError = nil
        subscriptionActivated = false
        statusText = "正在建立虚拟外设…"
        appendLog("[credential] \(RelocCredentialStore.shared.statusText)")
        let target = currentTargetLocation()

        let newSession = AccessoryLocationSession(
            initialLocation: target,
            microJitterEnabled: false,
            onEvent: { [weak self] event in
                Task { @MainActor in
                    self?.appendLog("[\(event.name)] \(event.detail)", isError: event.isError)
                }
            },
            onSnapshot: { [weak self] snapshot in
                Task { @MainActor in
                    guard let self else { return }
                    self.linkReady = snapshot.linkReady
                    self.authenticated = snapshot.authenticated
                    self.packetsAcknowledged = snapshot.packetsAcknowledged
                    if let error = snapshot.lastError {
                        self.lastError = error
                    }
                    if snapshot.isRunning {
                        if snapshot.authenticated {
                            self.activateSubscriptionOnce()
                            self.statusText = self.coreLocationByAccessory
                                ? "虚拟定位已生效"
                                : "虚拟外设已就绪，正在接管定位…"
                        } else {
                            self.statusText = "虚拟外设已连接，等待鉴权…"
                        }
                    }
                }
            },
            onAuthenticated: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    // 等 MFi 鉴权通过后再激活 CoreLocation，避免过早唤醒内置 GPS 污染 locationd 缓存
                    self.activateSubscriptionOnce()
                    self.statusText = self.coreLocationByAccessory ? "虚拟定位已生效" : "鉴权通过，正在接管定位…"
                }
            }
        )

        let keepAlive = BackgroundKeepAlive()
        keepAlive.onLocationUpdate = { [weak self, weak newSession] location in
            let producedByAccessory = location.sourceInformation?.isProducedByAccessory ?? false
            newSession?.markCoreLocationConfirmed(producedByAccessory)
            if !producedByAccessory {
                newSession?.setFallbackRealLocation(
                    TargetLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, altitude: location.altitude)
                )
            }
            Task { @MainActor in
                guard let self else { return }
                self.coreLocationByAccessory = producedByAccessory
                self.measuredCoordinateText = String(format: "%.6f, %.6f",
                                                     location.coordinate.latitude,
                                                     location.coordinate.longitude)
                if producedByAccessory {
                    self.statusText = "虚拟定位已生效"
                    self.keepAlive?.endTransientBackgroundBridge()
                } else {
                    self.realCoordinate = location.coordinate
                }
                self.recalculateDistance()
            }
        }
        keepAlive.onDiagnostic = { [weak self] event, details in
            Task { @MainActor in
                self?.appendLog("[keepalive] \(event) \(details)")
            }
        }
        keepAlive.onAuthorizationChange = { [weak self] status, _ in
            Task { @MainActor in
                guard let self else { return }
                self.authorizationStatus = status
                self.appendLog("[permission] \(Self.describe(status))")
            }
        }
        keepAlive.onForegroundResume = { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                // 从系统设置返回时自动刷新订阅并推送最新目标，无需手动再点刷新
                self.keepAlive?.refreshAfterLocationToggle()
                self.session?.notifyLocationUpdated()
                self.appendLog("[resume] 回到前台，已自动刷新定位订阅")
            }
        }
        authorizationStatus = keepAlive.authorizationStatus

        self.session = newSession
        self.keepAlive = keepAlive
        self.isRunning = true
        self.statusText = "正在启动…"

        keepAlive.prepareForSession()
        newSession.start(
            configuration: SessionConfiguration(mode: .send, intervalSeconds: 1.0, durationSeconds: 0),
            mfiSigner: signer
        )

        // 兜底：若 4 秒内尚未触发 onAuthenticated 回调，仍激活定位订阅避免卡住
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.activateSubscriptionOnce()
        }
    }

    func sessionNudge() {
        // 连续点击会让系统反复 Start/Stop 外设订阅，这里做 1.5s 节流
        let now = Date().timeIntervalSince1970
        guard now - lastNudgeAt > 1.5 else { return }
        lastNudgeAt = now
        keepAlive?.pulseLocationSubscription()
        session?.notifyLocationUpdated()
        showToast("已重新触发定位接管")
        appendLog("已执行应用内订阅脉冲与定位刷新")
    }

    private func recalculateDistance() {
        guard let real = realCoordinate else {
            distanceToTarget = nil
            return
        }
        let from = CLLocation(latitude: real.latitude, longitude: real.longitude)
        let to = CLLocation(latitude: targetWGS84.latitude, longitude: targetWGS84.longitude)
        distanceToTarget = from.distance(from: to)
    }

    static func describe(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "未决定"
        case .restricted: return "受限"
        case .denied: return "已拒绝"
        case .authorizedAlways: return "始终"
        case .authorizedWhenInUse: return "使用 App 期间"
        @unknown default: return "未知(\(status.rawValue))"
        }
    }

    func stop() {
        guard isRunning || session != nil else { return }
        session?.stop()
        keepAlive?.stop()
        session = nil
        keepAlive = nil
        subscriptionActivated = false
        isRunning = false
        linkReady = false
        authenticated = false
        coreLocationByAccessory = false
        measuredCoordinateText = "--"
        realCoordinate = nil
        distanceToTarget = nil
        statusText = "已停止"
        appendLog("已停止并尝试恢复真实定位")
    }

    func search() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        activeSearch?.cancel()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: targetWGS84,
            span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
        )
        let search = MKLocalSearch(request: request)
        self.activeSearch = search
        isSearching = true
        search.start { [weak self] response, error in
            Task { @MainActor in
                guard let self else { return }
                self.isSearching = false
                if let error {
                    self.lastError = "搜索失败：\(error.localizedDescription)"
                    return
                }
                self.searchResults = (response?.mapItems ?? []).prefix(20).map { item in
                    let p = item.placemark
                    return RelocPlace(
                        name: p.name ?? item.name ?? "未命名地点",
                        subtitle: p.title ?? "",
                        coordinate: p.coordinate
                    )
                }
            }
        }
    }

    func select(_ place: RelocPlace) {
        setTarget(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude, fromMap: true)
        recenterTargetToken += 1
    }

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private func appendLog(_ text: String, isError: Bool = false) {
        let line = (isError ? "⚠️ " : "") + text
        logs.append(line)
        if logs.count > 100 {
            logs.removeFirst(logs.count - 100)
        }
        // 同步到宿主 container_boot.log：插件界面里的协议日志也能随系统日志一起导出排查
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = docs.appendingPathComponent("container_boot.log")
        let entry = "[\(Self.logTimeFormatter.string(from: Date()))] [Reloc] \(line)\n"
        guard let data = entry.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}

extension RelocViewModel: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if self.pendingUserCenter && (status == .authorizedWhenInUse || status == .authorizedAlways) {
                self.userLocator.requestLocation()
                self.recenterUserToken += 1
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            if !self.isRunning {
                self.realCoordinate = loc.coordinate
                self.recalculateDistance()
            }
            if self.pendingUserCenter {
                self.pendingUserCenter = false
                self.recenterUserToken += 1
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.pendingUserCenter = false
        }
    }
}
