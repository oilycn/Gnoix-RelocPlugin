import CoreLocation
import Foundation
import MapKit
import Network
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Anti-Snapback Probe & Notifier

/// 远距离（>15 km）时 Apple 会通过 gs-loc 域名复核 Wi-Fi/基站位置。
/// 探测结果用于判断用户是否已经配置了防回弹规则，避免重复要求操作。
enum RelocAntiSnapbackStatus: Equatable {
    case unknown
    /// gs-loc 可访问：没有配置屏蔽规则，超远距离可能需要防回弹规则或刷新定位服务。
    case open
    /// gs-loc 不可访问但外网正常：防回弹规则已生效，全球任意距离一键秒锁。
    case blocked
    /// 整体离线：远距离通常不需要刷新，也不值得强制跳转设置。
    case offline
}

enum RelocAntiSnapbackProbe {
    private static func reachable(_ url: URL, timeout: TimeInterval) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return response is HTTPURLResponse
    }

    static func check() async -> RelocAntiSnapbackStatus {
        let gsGlobal = URL(string: "https://gs-loc.apple.com/clls/wloc")!
        let gsChina = URL(string: "https://gs-loc-cn.apple.com/clls/wloc")!
        let internet = URL(string: "https://captive.apple.com/hotspot-detect.html")!
        async let globalReachable = reachable(gsGlobal, timeout: 2.5)
        async let chinaReachable = reachable(gsChina, timeout: 2.5)
        async let netReachable = reachable(internet, timeout: 2.5)
        let (globalOK, chinaOK, netOK) = await (globalReachable, chinaReachable, netReachable)
        // 必须同时屏蔽 gs-loc.apple.com 与 gs-loc-cn.apple.com 才算防回弹真正生效
        if globalOK || chinaOK { return .open }
        return netOK ? .blocked : .offline
    }
}

enum RelocFarRefreshNotifier {
    private static let needCloseId = "gnoix.reloc.far.need_close"
    private static let reenableId = "gnoix.reloc.far.reenable"
    private static let lockedId = "gnoix.reloc.far.locked"

    static func requestAuthorization(completion: (() -> Void)? = nil) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else {
                DispatchQueue.main.async { completion?() }
                return
            }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in
                DispatchQueue.main.async { completion?() }
            }
        }
    }

    static func notifyNeedCloseLocationServices() {
        let content = UNMutableNotificationContent()
        content.title = "请关闭系统「定位服务」清缓存"
        content.body = "超过 15 km 需关闭定位服务约 18 秒再重开（到点会自动发通知），同时建议在设置中彻底关闭 Wi-Fi。"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.2, repeats: false)
        let request = UNNotificationRequest(identifier: needCloseId, content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [needCloseId])
        center.add(request)
    }

    static func scheduleReenable(after seconds: TimeInterval = 18.0) {
        let content = UNMutableNotificationContent()
        content.title = "缓存已清空，现在打开「定位服务」"
        content.body = "重新打开系统定位服务后会自动接管虚拟定位。"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1.0, seconds),
            repeats: false
        )
        let request = UNNotificationRequest(identifier: reenableId, content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reenableId])
        center.add(request)
    }

    static func notifyLockedSuccess() {
        let content = UNMutableNotificationContent()
        content.title = "虚拟定位已生效"
        content.body = "系统已成功切换为虚拟外设定位。"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.3, repeats: false)
        let request = UNNotificationRequest(identifier: lockedId, content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [lockedId])
        center.add(request)
    }

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [needCloseId, reenableId, lockedId])
        center.removeDeliveredNotifications(withIdentifiers: [needCloseId, reenableId, lockedId])
    }
}

// MARK: - Supporting UI Types

enum RelocMapStyle: String, CaseIterable, Identifiable {
    case standard
    case satellite
    case hybrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "标准"
        case .satellite: return "卫星"
        case .hybrid: return "混合"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: return "map"
        case .satellite: return "globe.asia.australia.fill"
        case .hybrid: return "map.fill"
        }
    }

    var mkMapType: MKMapType {
        switch self {
        case .standard: return .standard
        case .satellite: return .satellite
        case .hybrid: return .hybrid
        }
    }

    var next: RelocMapStyle {
        switch self {
        case .standard: return .hybrid
        case .hybrid: return .satellite
        case .satellite: return .standard
        }
    }
}

enum RelocTakeoverPhase: Equatable {
    case idle
    case connecting
    case authenticating
    case locking(stage: Int)
    case relaying(step: Int, total: Int)
    case active
    case needsFarDistanceHelp

    var isTakingOver: Bool {
        switch self {
        case .connecting, .authenticating, .locking, .relaying:
            return true
        case .idle, .active, .needsFarDistanceHelp:
            return false
        }
    }
}

struct RelocPlace: Identifiable {
    let id = UUID()
    let name: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D
}

// MARK: - Main ViewModel

@MainActor
final class RelocViewModel: NSObject, ObservableObject {
    /// 全局单例：避免在 Gnoix 切换 Tab 或关闭文件夹弹窗时销毁视图模型导致虚拟定位意外断开。
    static let shared = RelocViewModel()
    // MARK: Core Target & Session State
    @Published var targetWGS84 = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)
    @Published var targetPlaceName: String = "北京市"
    @Published var altitude: Double = 10
    @Published var isRunning = false
    @Published var linkReady = false
    @Published var authenticated = false
    @Published var packetsAcknowledged = 0
    @Published var statusText = "未启动"
    @Published var takeoverPhase: RelocTakeoverPhase = .idle
    @Published var lastError: String?
    @Published var logs: [String] = []

    // MARK: Search
    @Published var searchQuery = ""
    @Published var searchResults: [RelocPlace] = []
    @Published var isSearching = false

    // MARK: Credentials & CoreLocation State
    @Published var credentialStatus = RelocCredentialStore.shared.statusText
    @Published var hasCredentials = RelocCredentialStore.shared.hasCredentials
    @Published var coreLocationByAccessory = false
    @Published var measuredCoordinateText: String = "--"
    @Published var realCoordinate: CLLocationCoordinate2D?
    @Published var distanceToTarget: CLLocationDistance?
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var hasFreshRealFix = false
    @Published var locationServicesHelpNeeded = false
    @Published var showingCloseLocationPrompt = false
    @Published var antiSnapbackStatus: RelocAntiSnapbackStatus = .unknown

    // MARK: Map Camera & Visuals
    @Published var recenterTargetToken = 0
    @Published var recenterUserToken = 0
    @Published var fitRouteToken = 0
    @Published var toastMessage: String?
    @Published var mapStyle: RelocMapStyle = .standard {
        didSet { UserDefaults.standard.set(mapStyle.rawValue, forKey: Self.mapStyleKey) }
    }

    // MARK: Control Mode (Fixed / Route / Joystick)
    @Published var controlMode: LocationControlMode = .fixed {
        didSet { UserDefaults.standard.set(controlMode.rawValue, forKey: Self.controlModeKey) }
    }

    // MARK: Anti-Detection & Convenience Options
    @Published var microJitterEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(microJitterEnabled, forKey: Self.microJitterKey)
            session?.setMicroJitterEnabled(microJitterEnabled)
        }
    }
    @Published var hideBackgroundIndicator: Bool = false {
        didSet {
            UserDefaults.standard.set(hideBackgroundIndicator, forKey: Self.hideIndicatorKey)
            keepAlive?.setBackgroundIndicatorEnabled(!hideBackgroundIndicator)
        }
    }
    @Published var smartRelayEnabled: Bool = false {
        didSet { UserDefaults.standard.set(smartRelayEnabled, forKey: Self.smartRelayKey) }
    }

    // MARK: Joystick State
    @Published var joystickPreset: RouteTransportPreset = .walking {
        didSet {
            UserDefaults.standard.set(joystickPreset.rawValue, forKey: Self.joystickPresetKey)
            let speed = joystickPreset.defaultSpeedMps
            if abs(joystickSpeedMps - speed) > 0.01 {
                joystickSpeedMps = speed
            }
        }
    }
    @Published var joystickSpeedMps: Double = RouteTransportPreset.walking.defaultSpeedMps {
        didSet {
            UserDefaults.standard.set(joystickSpeedMps, forKey: Self.joystickSpeedKey)
            session?.setJoystickSpeed(joystickSpeedMps)
        }
    }
    @Published var joystickCruiseLocked = false
    @Published var joystickProgress: JoystickProgress?

    // MARK: Route Simulation State
    @Published var routeCreationMode: RouteCreationMode = .road
    @Published var routeWaypoints: [RouteWaypoint] = []
    @Published var routePoints: [RoutePoint] = []
    @Published var freehandBasePoints: [RoutePoint] = []
    @Published var routeTotalDistanceMeters: Double = 0
    @Published var isPlanningRoute = false
    @Published var isFreehandDrawingActive = false
    @Published var routePreset: RouteTransportPreset = .running {
        didSet {
            UserDefaults.standard.set(routePreset.rawValue, forKey: Self.routePresetKey)
            let defaultSpeed = routePreset.defaultSpeedMps
            if abs(routeSpeedMps - defaultSpeed) > 0.01 {
                routeSpeedMps = defaultSpeed
            }
            session?.setTrajectoryPreset(routePreset)
            if !isRunning && routeCreationMode == .road && routeWaypoints.count >= 2 && !oldValue.hasSameRoadTopology(as: routePreset) {
                replanRoadRoute()
            }
        }
    }
    @Published var routeSpeedMps: Double = RouteTransportPreset.running.defaultSpeedMps {
        didSet {
            UserDefaults.standard.set(routeSpeedMps, forKey: Self.routeSpeedKey)
            session?.setTrajectorySpeed(routeSpeedMps)
        }
    }
    @Published var routeLoopMode: RouteLoopMode = .once {
        didSet {
            UserDefaults.standard.set(routeLoopMode.rawValue, forKey: Self.routeLoopModeKey)
            session?.setTrajectoryLoopMode(routeLoopMode)
            if !isRunning {
                rebuildRouteForLoopModeChange()
            }
        }
    }
    @Published var routeStopGoalKind: RouteStopGoalKind = .none
    @Published var routeTargetDistanceKm: Double = 5.0
    @Published var routeTargetLaps: Int = 3
    @Published var routeRealisticMotion: Bool = true {
        didSet { session?.setTrajectoryRealisticMotion(routeRealisticMotion) }
    }
    @Published var routeBriefStops: Bool = false {
        didSet { session?.setTrajectoryBriefStops(routeBriefStops) }
    }
    @Published var routeStartProgress: Double = 0.0
    @Published var trajectoryProgress: TrajectoryProgress?
    @Published var isTrajectoryPaused = false

    // MARK: Favorites, History & Saved Routes
    @Published var favorites: [RelocSavedLocation] = []
    @Published var history: [RelocHistoryItem] = []
    @Published var savedRoutes: [SavedRoute] = []

    // MARK: Keys
    private static let controlModeKey = "gnoix.reloc.control.mode"
    private static let mapStyleKey = "gnoix.reloc.map.style"
    private static let microJitterKey = "gnoix.reloc.micro.jitter"
    private static let hideIndicatorKey = "gnoix.reloc.hide.indicator"
    private static let smartRelayKey = "gnoix.reloc.smart.relay"
    private static let joystickPresetKey = "gnoix.reloc.joystick.preset"
    private static let joystickSpeedKey = "gnoix.reloc.joystick.speed"
    private static let routePresetKey = "gnoix.reloc.route.preset"
    private static let routeSpeedKey = "gnoix.reloc.route.speed"
    private static let routeLoopModeKey = "gnoix.reloc.route.loop"

    private let targetLatKey = "gnoix.reloc.target.lat"
    private let targetLonKey = "gnoix.reloc.target.lon"
    private let targetAltKey = "gnoix.reloc.target.alt"
    private let realLatKey = "gnoix.reloc.real.lat"
    private let realLonKey = "gnoix.reloc.real.lon"

    // MARK: Internals
    private var session: AccessoryLocationSession?
    private var keepAlive: BackgroundKeepAlive?
    private var joystickDriver: JoystickDriver?
    private var trajectoryDriver: TrajectoryDriver?
    private var activeSearch: MKLocalSearch?
    private var geocodeTask: Task<Void, Never>?
    private var routePlanTask: Task<Void, Never>?
    private var lastNudgeAt: TimeInterval = 0
    private var subscriptionActivated = false
    private let userLocator = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pendingUserCenter = false
    private var farProbeTask: Task<Void, Never>?
    private var farRefreshTimeoutTask: Task<Void, Never>?
    private var lockWatchdogTask: Task<Void, Never>?
    private var recoveryReconnectTask: Task<Void, Never>?
    private var locationStopDebounceTask: Task<Void, Never>?
    private var restoreRealLocationTask: Task<Void, Never>?
    private var isRestoringRealLocation = false
    private var relayAdvanceTask: Task<Void, Never>?
    private var relayHops: [TargetLocation] = []
    private var relayHopIndex = 0
    private var hasActiveSentences = false
    private var consecutiveLockLossCount = 0
    private var sawLocationServicesOffAnytime = false
    private var waitingForAutoRefreshAuth = false
    private var notifyOnNextLockInBackground = false
    private var hasShownCloseLocationPromptInCycle = false
    private var awaitingFarRefresh = false
    private var sawLocationServicesOff = false
    private var targetAtSessionStart: CLLocationCoordinate2D?
    private let networkPathMonitor = NWPathMonitor()
    private let networkPathQueue = DispatchQueue(label: "com.gnoix.reloc.netpath", qos: .utility)
    private var lastNetworkSatisfied = true

    private override init() {
        super.init()
        let defaults = UserDefaults.standard
        if let lat = defaults.object(forKey: targetLatKey) as? Double,
           let lon = defaults.object(forKey: targetLonKey) as? Double {
            targetWGS84 = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        if defaults.object(forKey: targetAltKey) != nil {
            altitude = defaults.double(forKey: targetAltKey)
        }
        if let realLat = defaults.object(forKey: realLatKey) as? Double,
           let realLon = defaults.object(forKey: realLonKey) as? Double {
            realCoordinate = CLLocationCoordinate2D(latitude: realLat, longitude: realLon)
        }
        if let mode = defaults.string(forKey: Self.controlModeKey), let parsed = LocationControlMode(rawValue: mode) {
            controlMode = parsed
        }
        if let style = defaults.string(forKey: Self.mapStyleKey), let parsed = RelocMapStyle(rawValue: style) {
            mapStyle = parsed
        }
        if defaults.object(forKey: Self.microJitterKey) != nil {
            microJitterEnabled = defaults.bool(forKey: Self.microJitterKey)
        }
        if defaults.object(forKey: Self.hideIndicatorKey) != nil {
            hideBackgroundIndicator = defaults.bool(forKey: Self.hideIndicatorKey)
        }
        if defaults.object(forKey: Self.smartRelayKey) != nil {
            smartRelayEnabled = defaults.bool(forKey: Self.smartRelayKey)
        }
        if let preset = defaults.string(forKey: Self.joystickPresetKey), let parsed = RouteTransportPreset(rawValue: preset) {
            joystickPreset = parsed
        }
        if defaults.object(forKey: Self.joystickSpeedKey) != nil {
            joystickSpeedMps = defaults.double(forKey: Self.joystickSpeedKey)
        }
        if let rPreset = defaults.string(forKey: Self.routePresetKey), let parsed = RouteTransportPreset(rawValue: rPreset) {
            routePreset = parsed
        }
        if defaults.object(forKey: Self.routeSpeedKey) != nil {
            routeSpeedMps = defaults.double(forKey: Self.routeSpeedKey)
        }
        if let loop = defaults.string(forKey: Self.routeLoopModeKey), let parsed = RouteLoopMode(rawValue: loop) {
            routeLoopMode = parsed
        }

        favorites = RelocDataStore.shared.loadFavorites()
        history = RelocDataStore.shared.loadHistory()
        savedRoutes = RelocDataStore.shared.loadRoutes()

        userLocator.delegate = self
        userLocator.desiredAccuracy = kCLLocationAccuracyHundredMeters
        authorizationStatus = userLocator.authorizationStatus
        recalculateDistance()
        scheduleReverseGeocode(for: targetWGS84)

        // 对齐原版 Reloc：监听飞行模式/断网切换，离线瞬间立刻 5Hz 突发 + 轻推订阅加速锁定
        networkPathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasSatisfied = self.lastNetworkSatisfied
                self.lastNetworkSatisfied = satisfied
                if wasSatisfied && !satisfied && self.isRunning && !self.coreLocationByAccessory {
                    self.appendLog("[network] 检测到断网/飞行模式，立即 5Hz 突发加速接管")
                    self.session?.triggerFastBurst(seconds: 15.0)
                    if !self.hasActiveSentences {
                        self.keepAlive?.refreshAfterLocationToggle()
                    } else {
                        self.keepAlive?.nudgeLocationSubscription()
                    }
                }
            }
        }
        networkPathMonitor.start(queue: networkPathQueue)
    }

    // MARK: Computed Helpers

    var isFarDistance: Bool {
        (distanceToTarget ?? 0) > 15_000
    }

    var isJoystickActive: Bool {
        isRunning && controlMode == .joystick
    }

    var isRouteActive: Bool {
        isRunning && controlMode == .route
    }

    var canStartRoute: Bool {
        routePoints.count >= 2 && routeTotalDistanceMeters >= 5
    }

    var joystickSpeedKmh: Double { joystickSpeedMps * 3.6 }
    var routeSpeedKmh: Double { routeSpeedMps * 3.6 }

    /// 对齐原版 Reloc：>15 km 远距离需要关闭定位服务 18 秒才能彻底清掉 locationd 的 Wi-Fi/基站热缓存，
    /// 仅关 2 秒虽然能短暂锁上，但热缓存未过期很快会回弹；15 km 内 7 秒即可。
    var farRefreshCountdown: Int { isFarDistance ? 18 : 7 }
    var awaitingFarRefreshStatus: Bool { awaitingFarRefresh }

    var coordinateText: String {
        String(format: "%.5f, %.5f", targetWGS84.latitude, targetWGS84.longitude)
    }

    var isCurrentTargetFavorited: Bool {
        favorites.contains {
            RouteGeometry.distanceMeters(
                lat1: $0.latitude, lon1: $0.longitude,
                lat2: targetWGS84.latitude, lon2: targetWGS84.longitude
            ) < 25.0
        }
    }

    var activeHeadingDegrees: Double? {
        if isRouteActive { return trajectoryProgress?.bearingDegrees }
        if isJoystickActive { return joystickProgress?.headingDegrees }
        return nil
    }

    // MARK: General Actions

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
        if !isRunning {
            pendingUserCenter = true
            userLocator.requestLocation()
        }
    }

    func cycleMapStyle() {
        mapStyle = mapStyle.next
        showToast("地图样式：\(mapStyle.title)")
    }

    func setControlMode(_ mode: LocationControlMode) {
        guard !isRunning else {
            showToast("请先停止当前定位再切换模式")
            return
        }
        controlMode = mode
        if mode != .route {
            isFreehandDrawingActive = false
        }
    }

    // MARK: Target & Reverse Geocoding

    func setTarget(latitude: Double, longitude: Double, fromMap: Bool, placeName: String? = nil) {
        if isJoystickActive {
            showToast("摇杆漫游中，请先停止再修改目标")
            return
        }
        if isRouteActive {
            showToast("轨迹模拟中，请先停止再修改目标")
            return
        }
        var wgs = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        if fromMap && CoordinateTransform.isInMainlandChina(lat: latitude, lon: longitude) {
            wgs = CoordinateTransform.gcj02ToWGS84(lat: latitude, lon: longitude)
        }
        targetWGS84 = wgs
        persistTarget()
        recalculateDistance()
        if let placeName, !placeName.isEmpty {
            targetPlaceName = placeName
        } else {
            scheduleReverseGeocode(for: wgs)
        }

        if isRunning && controlMode == .fixed {
            // 运行中切换定点坐标：取消旧接力，若超距可继续接力或直接推送。
            cancelRelay()
            session?.locationBox.set(currentTargetLocation())
            session?.notifyLocationUpdated(resetKalman: true, burstSeconds: 10.0)
            showToast("已切换到新坐标")
        }
    }

    func updateAltitude(_ value: Double) {
        altitude = value
        persistTarget()
        if isJoystickActive {
            session?.updateJoystickAltitude(value)
        } else if isRunning && controlMode == .fixed {
            session?.locationBox.set(currentTargetLocation())
        }
    }

    private func scheduleReverseGeocode(for wgs: CLLocationCoordinate2D) {
        geocodeTask?.cancel()
        geocodeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            let queryCoord = CoordinateTransform.isInMainlandChina(lat: wgs.latitude, lon: wgs.longitude)
                ? CoordinateTransform.wgs84ToGCJ02(lat: wgs.latitude, lon: wgs.longitude)
                : wgs
            let loc = CLLocation(latitude: queryCoord.latitude, longitude: queryCoord.longitude)
            self.geocoder.cancelGeocode()
            if let placemarks = try? await self.geocoder.reverseGeocodeLocation(loc),
               let p = placemarks.first,
               !Task.isCancelled {
                let parts = [p.name, p.subLocality, p.locality].compactMap { $0 }.filter { !$0.isEmpty }
                if let best = parts.first {
                    self.targetPlaceName = best
                }
            }
        }
    }

    // MARK: Route Planning & Freehand Drawing

    func handleMapTap(_ mapCoordinate: CLLocationCoordinate2D) {
        if controlMode == .route && !isRunning {
            guard routeCreationMode == .road else { return }
            addRouteWaypoint(mapCoordinate: mapCoordinate, fromMap: true)
        } else {
            setTarget(latitude: mapCoordinate.latitude, longitude: mapCoordinate.longitude, fromMap: true)
        }
    }

    func addRouteWaypoint(mapCoordinate: CLLocationCoordinate2D, fromMap: Bool, name: String? = nil) {
        var wgs = mapCoordinate
        if fromMap && CoordinateTransform.isInMainlandChina(lat: mapCoordinate.latitude, lon: mapCoordinate.longitude) {
            wgs = CoordinateTransform.gcj02ToWGS84(lat: mapCoordinate.latitude, lon: mapCoordinate.longitude)
        }
        let wp = RouteWaypoint(
            name: name ?? "途经点 \(routeWaypoints.count + 1)",
            latitude: wgs.latitude,
            longitude: wgs.longitude,
            altitude: altitude
        )
        routeWaypoints.append(wp)
        freehandBasePoints = []
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        if routeWaypoints.count == 1 {
            targetWGS84 = wgs
            routePoints = [wp.routePoint]
            routeTotalDistanceMeters = 0
            persistTarget()
            recalculateDistance()
        } else {
            replanRoadRoute()
        }
    }

    func undoRouteWaypoint() {
        guard !isRunning else { return }
        if routeCreationMode == .freehand {
            clearRoute()
            return
        }
        guard !routeWaypoints.isEmpty else { return }
        routeWaypoints.removeLast()
        if routeWaypoints.count >= 2 {
            replanRoadRoute()
        } else if let first = routeWaypoints.first {
            routePoints = [first.routePoint]
            routeTotalDistanceMeters = 0
        } else {
            clearRoute()
        }
    }

    func reverseRoute() {
        guard !isRunning, routePoints.count >= 2 else { return }
        routeWaypoints.reverse()
        routePoints.reverse()
        freehandBasePoints.reverse()
        if let first = routePoints.first {
            targetWGS84 = first.coordinate
            recalculateDistance()
        }
        showToast("已反转轨迹方向")
    }

    func clearRoute() {
        guard !isRunning else { return }
        routePlanTask?.cancel()
        routeWaypoints = []
        routePoints = []
        freehandBasePoints = []
        routeTotalDistanceMeters = 0
        routeStartProgress = 0
        isPlanningRoute = false
        isFreehandDrawingActive = false
    }

    func setRouteCreationMode(_ mode: RouteCreationMode) {
        guard !isRunning else { return }
        routeCreationMode = mode
        isFreehandDrawingActive = (mode == .freehand)
        if mode == .freehand {
            showToast("请在地图上直接拖动绘制轨迹")
        }
    }

    func applyFreehandStroke(_ rawMapCoordinates: [CLLocationCoordinate2D]) {
        guard !isRunning, rawMapCoordinates.count >= 2 else { return }
        let wgsCoords = rawMapCoordinates.map { coord -> CLLocationCoordinate2D in
            CoordinateTransform.isInMainlandChina(lat: coord.latitude, lon: coord.longitude)
                ? CoordinateTransform.gcj02ToWGS84(lat: coord.latitude, lon: coord.longitude)
                : coord
        }

        let result: FreehandRouteResult?
        if freehandBasePoints.count >= 2 {
            result = FreehandRouteProcessor.appendStroke(
                to: freehandBasePoints,
                rawCoordinates: wgsCoords,
                defaultAltitude: altitude,
                preferredLoopMode: routeLoopMode
            )
        } else {
            result = FreehandRouteProcessor.processStroke(
                rawCoordinates: wgsCoords,
                defaultAltitude: altitude,
                preferredLoopMode: routeLoopMode
            )
        }

        guard let result else {
            showToast("手绘轨迹太短，请画长一点")
            return
        }

        freehandBasePoints = result.basePoints
        routePoints = result.points
        routeTotalDistanceMeters = result.totalDistanceMeters
        routeWaypoints = []
        if result.detectedClosedLoop && routeLoopMode == .once {
            routeLoopMode = .loop
            showToast("已自动识别闭合环线 · \(RouteGeometry.formatDistance(result.totalDistanceMeters))")
        } else {
            showToast("手绘轨迹 \(RouteGeometry.formatDistance(result.totalDistanceMeters))")
        }
        if let first = result.points.first {
            targetWGS84 = first.coordinate
            recalculateDistance()
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // 异步补齐真实地形海拔
        let snapshotPoints = result.points
        routePlanTask?.cancel()
        routePlanTask = Task { @MainActor [weak self] in
            let enriched = await RoadRoutePlanner.enrichElevationProfile(for: snapshotPoints)
            guard !Task.isCancelled, let self, self.routePoints.count == snapshotPoints.count else { return }
            self.routePoints = enriched
        }
    }

    private func replanRoadRoute() {
        guard routeWaypoints.count >= 2 else { return }
        routePlanTask?.cancel()
        isPlanningRoute = true
        let waypoints = routeWaypoints
        let preset = routePreset
        let loop = routeLoopMode
        routePlanTask = Task { @MainActor [weak self] in
            let result = await RoadRoutePlanner.planRoute(
                waypoints: waypoints,
                preset: preset,
                loopMode: loop,
                gcj02CorrectionEnabled: true
            )
            guard !Task.isCancelled, let self else { return }
            self.isPlanningRoute = false
            self.routePoints = result.points
            self.routeTotalDistanceMeters = result.totalDistanceMeters
            if let first = result.points.first {
                self.targetWGS84 = first.coordinate
                self.recalculateDistance()
            }
            if result.usedStraightFallback && !result.usedRoadRouting {
                self.showToast("道路规划不可用，已自动直线连接")
            }
        }
    }

    private func rebuildRouteForLoopModeChange() {
        if routeCreationMode == .freehand && freehandBasePoints.count >= 2 {
            let rebuilt = FreehandRouteProcessor.buildPolyline(
                fromBase: freehandBasePoints,
                closed: routeLoopMode == .loop
            )
            routePoints = rebuilt
            routeTotalDistanceMeters = RouteGeometry.totalDistance(of: rebuilt)
        } else if routeCreationMode == .road && routeWaypoints.count >= 3 {
            replanRoadRoute()
        }
    }

    func setRouteSpeedKmh(_ kmh: Double) {
        let range = routePreset.speedRangeKmh
        let clamped = min(range.upperBound, max(range.lowerBound, kmh))
        routeSpeedMps = clamped / 3.6
    }

    func toggleTrajectoryPause() {
        guard isRouteActive else { return }
        isTrajectoryPaused.toggle()
        session?.setTrajectoryPaused(isTrajectoryPaused)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Saved Routes & GPX

    func saveCurrentRoute(name: String) {
        guard routePoints.count >= 2 else {
            showToast("请先规划或绘制一条轨迹")
            return
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanName.isEmpty
            ? "\(routePreset.title) · \(RouteGeometry.formatDistance(routeTotalDistanceMeters))"
            : cleanName
        let saved = SavedRoute(
            name: title,
            waypoints: routeWaypoints,
            points: routePoints,
            preset: routePreset,
            speedMetersPerSecond: routeSpeedMps,
            loopMode: routeLoopMode,
            totalDistanceMeters: routeTotalDistanceMeters,
            isFreehand: routeCreationMode == .freehand,
            targetDistanceMeters: routeStopGoalKind == .distance ? routeTargetDistanceKm * 1000 : nil,
            targetLaps: routeStopGoalKind == .laps ? routeTargetLaps : nil
        )
        savedRoutes.insert(saved, at: 0)
        RelocDataStore.shared.saveRoutes(savedRoutes)
        showToast("已收藏路线：\(title)")
    }

    func loadSavedRoute(_ route: SavedRoute) {
        guard !isRunning else {
            showToast("请先停止定位再加载路线")
            return
        }
        controlMode = .route
        routeCreationMode = route.isFreehand ? .freehand : .road
        isFreehandDrawingActive = false
        routeWaypoints = route.waypoints
        routePoints = route.points
        freehandBasePoints = route.isFreehand ? route.points : []
        routeTotalDistanceMeters = route.totalDistanceMeters > 0
            ? route.totalDistanceMeters
            : RouteGeometry.totalDistance(of: route.points)
        routePreset = route.preset
        routeSpeedMps = route.speedMetersPerSecond
        routeLoopMode = route.loopMode
        if let dist = route.targetDistanceMeters {
            routeStopGoalKind = .distance
            routeTargetDistanceKm = max(0.5, dist / 1000.0)
        } else if let laps = route.targetLaps {
            routeStopGoalKind = .laps
            routeTargetLaps = max(1, laps)
        } else {
            routeStopGoalKind = .none
        }
        if let first = route.points.first {
            targetWGS84 = first.coordinate
            recalculateDistance()
        }
        fitRouteToken += 1
        showToast("已加载路线：\(route.name)")
    }

    func deleteSavedRoute(_ route: SavedRoute) {
        savedRoutes.removeAll { $0.id == route.id }
        RelocDataStore.shared.saveRoutes(savedRoutes)
    }

    func importGPX(from url: URL) {
        guard !isRunning else {
            showToast("请先停止定位再导入 GPX")
            return
        }
        do {
            let doc = try RelocGPXCodec.parse(url: url)
            let pts = doc.bestRoutePoints
            if pts.count >= 2 {
                controlMode = .route
                routeCreationMode = .freehand
                isFreehandDrawingActive = false
                routeWaypoints = doc.waypoints
                routePoints = pts
                freehandBasePoints = pts
                routeTotalDistanceMeters = RouteGeometry.totalDistance(of: pts)
                if let first = pts.first {
                    targetWGS84 = first.coordinate
                    recalculateDistance()
                }
                fitRouteToken += 1
                let label = doc.name ?? "GPX 轨迹"
                showToast("已导入「\(label)」(\(RouteGeometry.formatDistance(routeTotalDistanceMeters)))")
            } else if let only = pts.first {
                controlMode = .fixed
                setTarget(latitude: only.latitude, longitude: only.longitude, fromMap: false, placeName: doc.name)
                recenterOnTarget()
                showToast("已导入 GPX 航点")
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func exportCurrentRouteGPX() -> URL? {
        guard routePoints.count >= 2 else {
            showToast("当前没有可导出的轨迹")
            return nil
        }
        let name = "\(routePreset.title)_\(RouteGeometry.formatDistance(routeTotalDistanceMeters))"
        do {
            return try RelocGPXCodec.writeTemporaryGPX(name: name, points: routePoints)
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Favorites & History

    func toggleFavoriteCurrentTarget() {
        if let existing = favorites.first(where: {
            RouteGeometry.distanceMeters(
                lat1: $0.latitude, lon1: $0.longitude,
                lat2: targetWGS84.latitude, lon2: targetWGS84.longitude
            ) < 25.0
        }) {
            deleteFavorite(existing)
            showToast("已取消收藏")
        } else {
            addFavorite(name: targetPlaceName.isEmpty ? coordinateText : targetPlaceName, tag: "常用", note: "")
        }
    }

    func addFavorite(name: String, tag: String, note: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = RelocSavedLocation(
            name: clean.isEmpty ? coordinateText : clean,
            subtitle: coordinateText,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            tag: tag,
            latitude: targetWGS84.latitude,
            longitude: targetWGS84.longitude,
            altitude: altitude
        )
        favorites.insert(item, at: 0)
        RelocDataStore.shared.saveFavorites(favorites)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("已收藏：\(item.name)")
    }

    func deleteFavorite(_ item: RelocSavedLocation) {
        favorites.removeAll { $0.id == item.id }
        RelocDataStore.shared.saveFavorites(favorites)
    }

    func applySavedLocation(_ item: RelocSavedLocation) {
        if !isRunning && controlMode == .route {
            controlMode = .fixed
        }
        altitude = item.altitude
        setTarget(latitude: item.latitude, longitude: item.longitude, fromMap: false, placeName: item.name)
        recenterOnTarget()
    }

    func applyHistoryItem(_ item: RelocHistoryItem) {
        if !isRunning && controlMode == .route {
            controlMode = .fixed
        }
        altitude = item.altitude
        setTarget(latitude: item.latitude, longitude: item.longitude, fromMap: false, placeName: item.name)
        recenterOnTarget()
    }

    func clearHistory() {
        history = []
        RelocDataStore.shared.saveHistory([])
        showToast("已清空历史记录")
    }

    private func recordHistory(name: String, coordinate: CLLocationCoordinate2D, altitude: Double) {
        history.removeAll {
            RouteGeometry.distanceMeters(
                lat1: $0.latitude, lon1: $0.longitude,
                lat2: coordinate.latitude, lon2: coordinate.longitude
            ) < 30.0
        }
        let item = RelocHistoryItem(
            name: name.isEmpty ? String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude) : name,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            altitude: altitude
        )
        history.insert(item, at: 0)
        if history.count > 30 {
            history = Array(history.prefix(30))
        }
        RelocDataStore.shared.saveHistory(history)
    }

    // MARK: Joystick Controls

    func setJoystickPreset(_ preset: RouteTransportPreset) {
        joystickPreset = preset
    }

    func setJoystickSpeedKmh(_ kmh: Double) {
        let range = joystickPreset.speedRangeKmh
        let clamped = min(range.upperBound, max(range.lowerBound, kmh))
        joystickSpeedMps = clamped / 3.6
    }

    func updateJoystickInput(magnitude: Double, headingDegrees: Double?) {
        guard isJoystickActive else { return }
        session?.setJoystickVector(magnitude: magnitude, headingDegrees: headingDegrees)
    }

    func toggleJoystickCruiseLock() {
        guard isJoystickActive else { return }
        joystickCruiseLocked.toggle()
        session?.setJoystickCruiseLocked(joystickCruiseLocked)
        if var progress = joystickProgress {
            progress.isCruiseLocked = joystickCruiseLocked
            joystickProgress = progress
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Settings & Far-Distance Helpers

    func openAppLocationSettings() {
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.OpenAppSettings")
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func openSystemLocationServices() {
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.OpenLocationServices")
        // 注意：iOS 16+ 第三方 App 调用 App-Prefs: 会被系统强制重定向到「当前 App 设置页」，
        // 而不是「隐私与安全性 → 定位服务」，因此不再使用 App-Prefs:，避免误跳到 App 页面。
        var candidates: [String] = []
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 18 {
            candidates.append("settings-navigation://com.apple.Settings.PrivacyAndSecurity/LOCATION")
        }
        candidates.append("prefs:root=Privacy&path=LOCATION")
        openLocationSettingsCandidate(candidates, index: 0)
    }

    func copyLocationServicesShortcutURL() {
        UIPasteboard.general.string = "prefs:root=Privacy&path=LOCATION"
        showToast("已复制定位服务跳转链接，可添加到快捷指令")
    }

    private func openLocationSettingsCandidate(_ list: [String], index: Int) {
        guard index < list.count, let url = URL(string: list[index]) else {
            locationServicesHelpNeeded = true
            showToast("请手动进入：设置 › 隐私与安全性 › 定位服务")
            return
        }
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            if !success {
                Task { @MainActor in
                    self?.openLocationSettingsCandidate(list, index: index + 1)
                }
            }
        }
    }

    func copyProxyRules(_ format: RelocProxyRuleFormat = .surge) {
        UIPasteboard.general.string = format.content
        showToast("已复制 \(format.shortTitle) 防回弹规则")
    }

    func refreshAntiSnapbackStatus() {
        farProbeTask?.cancel()
        farProbeTask = Task { @MainActor [weak self] in
            let status = await RelocAntiSnapbackProbe.check()
            guard !Task.isCancelled, let self else { return }
            self.antiSnapbackStatus = status
        }
    }

    func launchFarDistanceRefresh() {
        guard isRunning else { return }
        awaitingFarRefresh = true
        sawLocationServicesOff = false
        RelocFarRefreshNotifier.cancel()
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.FarDistanceRefresh")
        statusText = "请在定位服务中关闭再打开"
        showToast("即将打开定位服务：关闭后等 \(farRefreshCountdown) 秒再打开")
        appendLog("[far] 远距离刷新：等待用户开关定位服务")
        farRefreshTimeoutTask?.cancel()
        farRefreshTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard !Task.isCancelled, let self, self.awaitingFarRefresh else { return }
            self.awaitingFarRefresh = false
            RelocFarRefreshNotifier.cancel()
            self.statusText = self.coreLocationByAccessory ? "定位已生效" : "正在自动接管定位…"
        }
        RelocFarRefreshNotifier.requestAuthorization { [weak self] in
            guard let self, self.isRunning else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.openSystemLocationServices()
            }
        }
    }

    private func beginLocationOffCountdown(source: String) {
        guard isRunning, !sawLocationServicesOffAnytime else { return }
        sawLocationServicesOffAnytime = true
        sawLocationServicesOff = true
        waitingForAutoRefreshAuth = false
        hasShownCloseLocationPromptInCycle = false
        showingCloseLocationPrompt = false
        lockWatchdogTask?.cancel()
        lockWatchdogTask = nil
        recoveryReconnectTask?.cancel()
        recoveryReconnectTask = nil
        locationStopDebounceTask?.cancel()
        locationStopDebounceTask = nil

        // 关闭定位后立即向系统注册本地定时通知（即使后台进程稍后被挂起，系统仍会准点弹窗提醒重开）
        let waitSec = farRefreshCountdown
        keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.LocationOffCountdown")
        statusText = "定位已关闭，请等 \(waitSec) 秒后再打开"
        appendLog("[far] 检测到定位服务关闭(\(source))，已启动 \(waitSec) 秒倒计时并注册到点通知")
        session?.triggerFastBurst(seconds: TimeInterval(waitSec) + 30.0)
        RelocFarRefreshNotifier.scheduleReenable(after: TimeInterval(waitSec))
    }

    private func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        guard isRunning else { return }
        if status == .denied || status == .restricted {
            beginLocationOffCountdown(source: "auth_denied")
        } else if status == .authorizedAlways || status == .authorizedWhenInUse {
            locationStopDebounceTask?.cancel()
            locationStopDebounceTask = nil
            let wasOff = sawLocationServicesOffAnytime || sawLocationServicesOff
            if wasOff {
                sawLocationServicesOffAnytime = false
                sawLocationServicesOff = false
                waitingForAutoRefreshAuth = false
                notifyOnNextLockInBackground = true
                RelocFarRefreshNotifier.cancel()
                statusText = "定位已重开，正在接管…"
                appendLog("[far] 检测到定位服务重新开启，启动恢复监控")
                keepAlive?.refreshAfterLocationToggle()
                session?.triggerFastBurst(seconds: 20.0)
                scheduleRecoveryReconnectIfNeeded(reason: "location_services_recovered")
            }
        }
    }

    /// 对齐原版 Reloc postRefreshRecoveryWatchdog：重开定位后 2.5s 轻推，7.0s 若仍无 0xFFFA 再软重连。
    private func scheduleRecoveryReconnectIfNeeded(reason: String) {
        recoveryReconnectTask?.cancel()
        recoveryReconnectTask = Task { @MainActor [weak self] in
            // 2.5s：若 0xFFFA 还没回来，唤醒订阅
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self, self.isRunning, !self.coreLocationByAccessory else { return }
            if !self.hasActiveSentences {
                self.appendLog("[recovery] 2.5s 未收到 0xFFFA，轻推 CoreLocation 订阅")
                self.keepAlive?.refreshAfterLocationToggle()
                self.keepAlive?.nudgeLocationSubscription()
            } else {
                self.session?.triggerFastBurst(seconds: 15.0)
                self.keepAlive?.nudgeLocationSubscription()
            }

            // 7.0s：若 0xFFFA 依然缺失，软重连虚拟外设链路
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled, self.isRunning, !self.coreLocationByAccessory else { return }
            if !self.hasActiveSentences {
                self.appendLog("[recovery] 7.0s 仍未收到 0xFFFA，自动重建外设链路")
                self.statusText = "正在重建外设连接…"
                self.session?.requestLinkReconnect(reason: reason)
                self.keepAlive?.nudgeLocationSubscription()
            }
        }
    }

    // MARK: Session Start / Stop & Auto-Takeover Engine

    func start() {
        guard !isRunning else { return }
        refreshCredentials()
        guard let signer = RelocCredentialStore.shared.loadSigner() else {
            lastError = "未找到有效的 MFi 凭据，请先导入 certificate.p7b 与 identity.pk8。"
            statusText = "缺少 MFi 凭据"
            return
        }

        if controlMode == .route && !canStartRoute {
            showToast("请先在地图点选或绘制至少 2 个点的轨迹")
            return
        }

        lastError = nil
        subscriptionActivated = false
        awaitingFarRefresh = false
        hasFreshRealFix = false
        hasActiveSentences = false
        consecutiveLockLossCount = 0
        sawLocationServicesOffAnytime = false
        waitingForAutoRefreshAuth = false
        notifyOnNextLockInBackground = false
        hasShownCloseLocationPromptInCycle = false
        showingCloseLocationPrompt = false
        locationServicesHelpNeeded = false
        sawLocationServicesOff = false
        isFreehandDrawingActive = false
        farRefreshTimeoutTask?.cancel()
        lockWatchdogTask?.cancel()
        recoveryReconnectTask?.cancel()
        locationStopDebounceTask?.cancel()
        restoreRealLocationTask?.cancel()
        restoreRealLocationTask = nil
        isRestoringRealLocation = false
        userLocator.stopUpdatingLocation()
        cancelRelay()
        RelocFarRefreshNotifier.cancel()
        RelocFarRefreshNotifier.requestAuthorization()

        takeoverPhase = .connecting
        statusText = "正在连接虚拟外设…"
        appendLog("[start] 模式=\(controlMode.title) 凭据=\(RelocCredentialStore.shared.statusText)")

        // 构建初始目标 & 可选智能接力跃迁路径（15–80 km 且未配防回弹规则时自动启用）
        var initialTarget = currentTargetLocation()
        if controlMode == .fixed,
           smartRelayEnabled,
           antiSnapbackStatus != .blocked,
           let real = realCoordinate,
           let dist = distanceToTarget,
           dist > 15_000 && dist <= 80_000 {
            let hops = buildRelayHops(from: real, to: targetWGS84, altitude: altitude, stepMeters: 11_000)
            if hops.count >= 2 {
                relayHops = hops
                relayHopIndex = 0
                initialTarget = hops[0]
                appendLog("[relay] 启动智能接力跃迁：总距 \(Int(dist / 1000)) km，分 \(hops.count) 步自动跨过 15 km 限制")
            }
        }

        targetAtSessionStart = initialTarget.latitude.isFinite
            ? CLLocationCoordinate2D(latitude: initialTarget.latitude, longitude: initialTarget.longitude)
            : targetWGS84

        recordHistory(name: targetPlaceName, coordinate: targetWGS84, altitude: altitude)

        // 构建模式对应的驱动器
        var activeTrajectory: TrajectoryDriver?
        var activeJoystick: JoystickDriver?

        switch controlMode {
        case .fixed:
            trajectoryDriver = nil
            trajectoryProgress = nil
            isTrajectoryPaused = false
            joystickDriver = nil
            joystickProgress = nil
            joystickCruiseLocked = false

        case .route:
            let goalDist: Double? = (routeStopGoalKind == .distance) ? max(100, routeTargetDistanceKm * 1000.0) : nil
            let goalLaps: Int? = (routeStopGoalKind == .laps) ? max(1, routeTargetLaps) : nil
            guard let driver = TrajectoryDriver(
                points: routePoints,
                preset: routePreset,
                speedMetersPerSecond: routeSpeedMps,
                loopMode: routeLoopMode,
                realisticMotionEnabled: routeRealisticMotion,
                waitForStartLock: true,
                initialProgress: routeStartProgress,
                targetTotalDistanceMeters: goalDist,
                targetLaps: goalLaps,
                briefStopsEnabled: routeBriefStops
            ) else {
                showToast("轨迹点无效，无法启动模拟")
                return
            }
            initialTarget = driver.currentTargetLocation()
            targetAtSessionStart = CLLocationCoordinate2D(latitude: initialTarget.latitude, longitude: initialTarget.longitude)
            trajectoryDriver = driver
            trajectoryProgress = driver.initialProgress()
            isTrajectoryPaused = false
            activeTrajectory = driver
            joystickDriver = nil
            joystickProgress = nil
            joystickCruiseLocked = false

        case .joystick:
            let driver = JoystickDriver(
                initialLocation: initialTarget,
                maxSpeedMps: joystickSpeedMps,
                realisticMotionEnabled: true,
                waitForStartLock: true
            )
            joystickDriver = driver
            joystickProgress = driver.initialProgress()
            joystickCruiseLocked = false
            activeJoystick = driver
            trajectoryDriver = nil
            trajectoryProgress = nil
            isTrajectoryPaused = false
        }

        let newSession = AccessoryLocationSession(
            initialLocation: initialTarget,
            microJitterEnabled: microJitterEnabled,
            trajectoryDriver: activeTrajectory,
            joystickDriver: activeJoystick,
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
                    self.hasActiveSentences = !snapshot.activeSentences.isEmpty
                    if let error = snapshot.lastError {
                        self.lastError = error
                    }
                    if snapshot.isRunning {
                        if snapshot.authenticated {
                            self.activateSubscriptionOnce()
                            if !self.coreLocationByAccessory {
                                if case .connecting = self.takeoverPhase {
                                    self.takeoverPhase = .locking(stage: 1)
                                    self.statusText = "外设已就绪，等待系统接管…"
                                } else if case .authenticating = self.takeoverPhase {
                                    self.takeoverPhase = .locking(stage: 1)
                                    self.statusText = "外设已就绪，等待系统接管…"
                                }
                            }
                        } else if snapshot.linkReady {
                            self.takeoverPhase = .authenticating
                            self.statusText = "外设已连接，正在鉴权…"
                        }
                    }
                }
            },
            onTrajectoryProgress: { [weak self] progress in
                Task { @MainActor in
                    guard let self else { return }
                    self.trajectoryProgress = progress
                    self.isTrajectoryPaused = progress.isPaused
                    self.targetWGS84 = CLLocationCoordinate2D(
                        latitude: progress.currentLocation.latitude,
                        longitude: progress.currentLocation.longitude
                    )
                    self.recalculateDistance()
                    if progress.isCompleted {
                        self.statusText = "轨迹已完成"
                    }
                }
            },
            onJoystickProgress: { [weak self] progress in
                Task { @MainActor in
                    guard let self else { return }
                    self.joystickProgress = progress
                    self.joystickCruiseLocked = progress.isCruiseLocked
                    self.targetWGS84 = CLLocationCoordinate2D(
                        latitude: progress.currentLocation.latitude,
                        longitude: progress.currentLocation.longitude
                    )
                    self.persistTarget()
                    self.recalculateDistance()
                }
            },
            onAuthenticated: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if self.waitingForAutoRefreshAuth && self.sawLocationServicesOffAnytime {
                        self.waitingForAutoRefreshAuth = false
                        self.statusText = "已自动刷新，现在打开「定位服务」即可"
                        self.appendLog("[auto-refresh] 后台外设重建并鉴权成功，通知用户立即重开定位服务")
                        RelocFarRefreshNotifier.scheduleReenable(after: 0.4)
                        return
                    }
                    self.activateSubscriptionOnce()
                    if !self.coreLocationByAccessory {
                        self.takeoverPhase = .locking(stage: 1)
                        self.statusText = "鉴权通过，等待系统接管…"
                    }
                }
            },
            onLocationRequested: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    self.hasActiveSentences = true
                    self.locationStopDebounceTask?.cancel()
                    self.locationStopDebounceTask = nil
                    self.recoveryReconnectTask?.cancel()
                    self.recoveryReconnectTask = nil
                    self.appendLog("[takeover] 系统已订阅虚拟 GPS (0xFFFA)")
                    self.scheduleLockWatchdog()
                }
            },
            onLocationStopped: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    self.hasActiveSentences = false
                    self.appendLog("[takeover] 系统暂停订阅 (0xFFFC)")
                    // 关键：在系统设置页关闭「定位服务」时，iOS 往往延迟到切回前台才回调 didChangeAuthorization，
                    // 但 0xFFFC 会通过 iAP2 通道在后台毫秒级到达！因此去抖 0.8s 后直接启动倒计时并注册系统通知。
                    guard !self.sawLocationServicesOffAnytime else { return }
                    self.keepAlive?.beginTransientBackgroundBridge(reason: "Reloc.StopDebounce")
                    self.locationStopDebounceTask?.cancel()
                    self.locationStopDebounceTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        guard !Task.isCancelled, let self, self.isRunning, !self.hasActiveSentences else { return }
                        let inBackground = UIApplication.shared.applicationState != .active
                        let auth = self.keepAlive?.authorizationStatus ?? self.authorizationStatus
                        if inBackground || auth == .denied || auth == .restricted {
                            self.beginLocationOffCountdown(source: "0xFFFC_background")
                        }
                    }
                }
            },
            onSubscriptionRestarted: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    self.hasActiveSentences = true
                    self.keepAlive?.refreshAfterLocationToggle()
                    self.session?.triggerFastBurst(seconds: 15.0)
                }
            },
            onReconnecting: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isRunning else { return }
                    self.hasActiveSentences = false
                    self.statusText = "外设链路重连中…"
                }
            }
        )

        let keepAlive = BackgroundKeepAlive()
        keepAlive.setBackgroundIndicatorEnabled(!hideBackgroundIndicator)
        keepAlive.onLocationUpdate = { [weak self, weak newSession] location in
            let producedByAccessory = location.sourceInformation?.isProducedByAccessory ?? false
            newSession?.markCoreLocationConfirmed(producedByAccessory)
            if !producedByAccessory {
                newSession?.setFallbackRealLocation(
                    TargetLocation(
                        latitude: location.coordinate.latitude,
                        longitude: location.coordinate.longitude,
                        altitude: location.altitude
                    )
                )
            }
            Task { @MainActor in
                guard let self else { return }
                let wasConfirmed = self.coreLocationByAccessory
                self.measuredCoordinateText = String(
                    format: "%.5f, %.5f",
                    location.coordinate.latitude,
                    location.coordinate.longitude
                )

                // 对齐原版 Reloc：校验 isProducedByAccessory 且实测点距目标点在容差范围内，
                // 并用 consecutiveLockLossCount 过滤偶发单帧抖动，避免误判回弹。
                let expected = self.session?.currentComparisonLocation() ?? self.currentTargetLocation()
                let distToExpected = RouteGeometry.distanceMeters(
                    lat1: location.coordinate.latitude,
                    lon1: location.coordinate.longitude,
                    lat2: expected.latitude,
                    lon2: expected.longitude
                )
                let isConfirmedNow = producedByAccessory && distToExpected < 120.0

                if isConfirmedNow {
                    self.consecutiveLockLossCount = 0
                } else if wasConfirmed {
                    self.consecutiveLockLossCount += 1
                    let requiredMisses = producedByAccessory ? 3 : 2
                    if self.consecutiveLockLossCount < requiredMisses {
                        return
                    }
                }

                self.coreLocationByAccessory = isConfirmedNow

                if isConfirmedNow {
                    self.lockWatchdogTask?.cancel()
                    self.lockWatchdogTask = nil
                    self.recoveryReconnectTask?.cancel()
                    self.recoveryReconnectTask = nil
                    self.showingCloseLocationPrompt = false
                    self.hasShownCloseLocationPromptInCycle = false
                    self.keepAlive?.endTransientBackgroundBridge()

                    if self.notifyOnNextLockInBackground {
                        self.notifyOnNextLockInBackground = false
                        if UIApplication.shared.applicationState != .active {
                            RelocFarRefreshNotifier.notifyLockedSuccess()
                        }
                    }

                    if self.awaitingFarRefresh || self.sawLocationServicesOff {
                        self.awaitingFarRefresh = false
                        self.sawLocationServicesOff = false
                        self.farRefreshTimeoutTask?.cancel()
                        RelocFarRefreshNotifier.cancel()
                        self.showToast("远距离定位接管成功")
                    }

                    if !self.relayHops.isEmpty && self.relayHopIndex < self.relayHops.count - 1 {
                        self.scheduleNextRelayHop()
                    } else {
                        if !self.relayHops.isEmpty {
                            self.relayHops = []
                            self.showToast("智能接力完成，已精准锁定目标")
                        }
                        self.takeoverPhase = .active
                        self.statusText = self.activeStatusTitle
                        if !wasConfirmed {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                    }
                } else {
                    if !producedByAccessory && self.isUsableRealFix(location) {
                        self.realCoordinate = location.coordinate
                        self.persistRealCoordinate(location.coordinate)
                        self.hasFreshRealFix = true
                    }
                    // 对齐原版 Reloc：掉锁时绝不发空帧，仅 5Hz 突发 + 非破坏性 nudge + 温和监控
                    if wasConfirmed && !self.awaitingFarRefresh && !self.sawLocationServicesOffAnytime {
                        self.takeoverPhase = .locking(stage: 1)
                        self.statusText = "定位已回弹，正在重新接管…"
                        self.session?.triggerFastBurst(seconds: 15.0)
                        self.keepAlive?.nudgeLocationSubscription()
                        self.scheduleLockWatchdog()
                    }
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
                self.handleAuthorizationChange(status)
            }
        }
        keepAlive.onForegroundResume = { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.refreshAntiSnapbackStatus()
                let auth = self.keepAlive?.authorizationStatus ?? self.authorizationStatus
                self.authorizationStatus = auth
                // 关键：已经稳定锁定外设定位时，切回前台绝对不要调用 refreshAfterLocationToggle()，
                // 否则会销毁并重建 CLBackgroundActivitySession，反而触发 locationd 重新评估并回弹！
                guard !self.coreLocationByAccessory || !self.hasActiveSentences else { return }
                if auth == .authorizedAlways || auth == .authorizedWhenInUse {
                    self.keepAlive?.refreshAfterLocationToggle()
                    self.session?.triggerFastBurst(seconds: 15.0)
                    if self.awaitingFarRefresh && !self.sawLocationServicesOff {
                        self.awaitingFarRefresh = false
                        self.farRefreshTimeoutTask?.cancel()
                        RelocFarRefreshNotifier.cancel()
                    }
                    if !self.hasActiveSentences || self.sawLocationServicesOffAnytime {
                        self.sawLocationServicesOffAnytime = false
                        self.scheduleRecoveryReconnectIfNeeded(reason: "foreground_resume_recovery")
                    }
                }
            }
        }

        authorizationStatus = keepAlive.authorizationStatus
        self.session = newSession
        self.keepAlive = keepAlive
        self.isRunning = true

        keepAlive.prepareForSession()
        newSession.start(
            configuration: SessionConfiguration(mode: .send, intervalSeconds: 1.0, durationSeconds: 0),
            mfiSigner: signer
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.activateSubscriptionOnce()
        }

        refreshAntiSnapbackStatus()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private var activeStatusTitle: String {
        switch controlMode {
        case .fixed: return "定点定位已生效"
        case .route: return isTrajectoryPaused ? "轨迹已暂停" : "轨迹模拟运行中"
        case .joystick: return joystickCruiseLocked ? "摇杆巡航中" : "摇杆漫游已生效"
        }
    }

    /// 完全对齐原版 Reloc 的非破坏性 Lock Watchdog：
    /// 2.0s 与 5.0s 仅执行 5Hz 突发 + 非破坏性 nudge（绝不发空帧或断开 0xFFFA），
    /// 8.0s 仍未锁定时通过 Gnoix 顶部通知栏提示关闭系统定位服务清缓存（远距离需关 18 秒）。
    private func scheduleLockWatchdog() {
        lockWatchdogTask?.cancel()
        lockWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.isRunning, !self.coreLocationByAccessory,
                  !self.sawLocationServicesOffAnytime else { return }
            self.session?.triggerFastBurst(seconds: 12.0)
            self.keepAlive?.nudgeLocationSubscription()

            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, self.isRunning, !self.coreLocationByAccessory,
                  !self.sawLocationServicesOffAnytime else { return }
            self.session?.triggerFastBurst(seconds: 10.0)
            self.keepAlive?.nudgeLocationSubscription()

            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, self.isRunning, !self.coreLocationByAccessory,
                  !self.sawLocationServicesOffAnytime else { return }
            self.takeoverPhase = .needsFarDistanceHelp
            self.statusText = self.isFarDistance
                ? "请关闭系统「定位服务」\(self.farRefreshCountdown) 秒后再开"
                : "等待系统切换，可点刷新或开关定位"
            if !self.hasShownCloseLocationPromptInCycle {
                self.hasShownCloseLocationPromptInCycle = true
                RelocFarRefreshNotifier.notifyNeedCloseLocationServices()
            }
        }
    }

    // MARK: Smart Relay Stepping (15-80 km Auto Bypass)

    private func buildRelayHops(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        altitude: Double,
        stepMeters: Double
    ) -> [TargetLocation] {
        let total = RouteGeometry.distanceMeters(
            lat1: start.latitude, lon1: start.longitude,
            lat2: end.latitude, lon2: end.longitude
        )
        let steps = max(2, Int(ceil(total / stepMeters)))
        var hops: [TargetLocation] = []
        hops.reserveCapacity(steps)
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let lat = start.latitude + (end.latitude - start.latitude) * t
            let lon = start.longitude + (end.longitude - start.longitude) * t
            hops.append(TargetLocation(latitude: lat, longitude: lon, altitude: altitude))
        }
        return hops
    }

    private func scheduleNextRelayHop() {
        guard relayAdvanceTask == nil else { return }
        let nextIndex = relayHopIndex + 1
        let total = relayHops.count
        guard nextIndex < total else { return }
        takeoverPhase = .relaying(step: nextIndex, total: total)
        statusText = "智能接力跃迁 (\(nextIndex)/\(total))…"

        relayAdvanceTask = Task { @MainActor [weak self] in
            // 给 locationd 1.1s 稳定融合当前跳点，再前进下一跳
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled, let self, self.isRunning, nextIndex < self.relayHops.count else {
                self?.relayAdvanceTask = nil
                return
            }
            self.relayHopIndex = nextIndex
            let nextLoc = self.relayHops[nextIndex]
            self.session?.locationBox.set(nextLoc)
            self.session?.notifyLocationUpdated(resetKalman: false, burstSeconds: 6.0)
            self.appendLog("[relay] 跃迁至第 \(nextIndex + 1)/\(total) 跳")
            self.relayAdvanceTask = nil
        }
    }

    private func cancelRelay() {
        relayAdvanceTask?.cancel()
        relayAdvanceTask = nil
        relayHops = []
        relayHopIndex = 0
    }

    /// 一键完整刷新：与「手动停止再重新开始」完全等价（彻底重建虚拟外设会话与后台订阅），
    /// 解决原先脉冲刷新效果不如开关重启的问题。
    func sessionNudge() {
        guard isRunning else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastNudgeAt > 1.5 else { return }
        lastNudgeAt = now
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        appendLog("[refresh] 执行一键完整重启刷新（等价于停止再开启）")
        stop()
        statusText = "正在重启虚拟外设…"
        showToast("正在重新启动虚拟定位…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.isRunning else { return }
            self.start()
        }
    }

    func stop() {
        guard isRunning || session != nil else { return }
        farProbeTask?.cancel()
        farProbeTask = nil
        farRefreshTimeoutTask?.cancel()
        farRefreshTimeoutTask = nil
        lockWatchdogTask?.cancel()
        lockWatchdogTask = nil
        recoveryReconnectTask?.cancel()
        recoveryReconnectTask = nil
        locationStopDebounceTask?.cancel()
        locationStopDebounceTask = nil
        cancelRelay()
        RelocFarRefreshNotifier.cancel()

        awaitingFarRefresh = false
        sawLocationServicesOff = false
        sawLocationServicesOffAnytime = false
        waitingForAutoRefreshAuth = false
        notifyOnNextLockInBackground = false
        hasShownCloseLocationPromptInCycle = false
        showingCloseLocationPrompt = false
        hasFreshRealFix = false
        hasActiveSentences = false
        consecutiveLockLossCount = 0
        targetAtSessionStart = nil

        session?.stop()
        keepAlive?.stop()
        session = nil
        keepAlive = nil
        joystickDriver = nil
        joystickProgress = nil
        joystickCruiseLocked = false
        trajectoryDriver = nil
        trajectoryProgress = nil
        isTrajectoryPaused = false
        subscriptionActivated = false
        isRunning = false
        linkReady = false
        authenticated = false
        coreLocationByAccessory = false
        measuredCoordinateText = "--"
        takeoverPhase = .idle
        recalculateDistance()
        statusText = "正在恢复真实定位…"
        appendLog("[stop] 已停止虚拟外设，正在主动拉取真实定位刷新系统缓存")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        startRealLocationRestoration()
    }

    /// 对齐原版 Reloc：停止外设后等待 0.65s 让空帧 NMEA 与 iAP2 RST 刷完，
    /// 再主动用 CLLocationManager 拉取真实定位，强制 locationd 清掉残留的外设缓存。
    private func startRealLocationRestoration() {
        restoreRealLocationTask?.cancel()
        isRestoringRealLocation = true
        restoreRealLocationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, let self, !self.isRunning, self.isRestoringRealLocation else { return }

            let auth = self.userLocator.authorizationStatus
            guard auth == .authorizedAlways || auth == .authorizedWhenInUse else {
                self.isRestoringRealLocation = false
                self.statusText = "已停止"
                return
            }

            self.userLocator.desiredAccuracy = kCLLocationAccuracyBest
            self.userLocator.startUpdatingLocation()
            self.userLocator.requestLocation()

            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, !self.isRunning, self.isRestoringRealLocation else { return }
            self.userLocator.stopUpdatingLocation()
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, !self.isRunning, self.isRestoringRealLocation else { return }
            self.userLocator.startUpdatingLocation()
            self.userLocator.requestLocation()

            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled, !self.isRunning, self.isRestoringRealLocation else { return }
            self.userLocator.stopUpdatingLocation()
            self.isRestoringRealLocation = false
            self.statusText = "已停止（若仍滞留，请关防回弹规则或开关一次定位服务）"
            self.showToast("若位置未立即恢复，可暂时关闭防回弹规则或开关定位服务")
        }
    }

    // MARK: Search (Supports Place Search + Direct Coordinate Paste!)

    func search() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        // 支持直接输入或粘贴坐标，如 "39.9042, 116.4074" 或 "39.9042 116.4074"
        if let parsed = parseDirectCoordinate(query) {
            searchResults = []
            setTarget(latitude: parsed.latitude, longitude: parsed.longitude, fromMap: false)
            recenterOnTarget()
            showToast("已跳转到输入坐标 (WGS-84)")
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
                    self.showToast("搜索失败：\(error.localizedDescription)")
                    return
                }
                self.searchResults = (response?.mapItems ?? []).prefix(15).map { item in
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

    private func parseDirectCoordinate(_ text: String) -> CLLocationCoordinate2D? {
        let normalized = text
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: ";", with: ",")
        let parts = normalized
            .components(separatedBy: CharacterSet(charactersIn: ", \t"))
            .filter { !$0.isEmpty }
        guard parts.count == 2,
              let a = Double(parts[0]),
              let b = Double(parts[1]),
              a.isFinite, b.isFinite else {
            return nil
        }
        if (-90...90).contains(a) && (-180...180).contains(b) {
            return CLLocationCoordinate2D(latitude: a, longitude: b)
        }
        return nil
    }

    func select(_ place: RelocPlace) {
        if controlMode == .route && !isRunning {
            addRouteWaypoint(mapCoordinate: place.coordinate, fromMap: true, name: place.name)
            recenterTargetToken += 1
        } else {
            setTarget(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude, fromMap: true, placeName: place.name)
            recenterTargetToken += 1
        }
    }

    // MARK: Persistence & Helpers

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

    private func persistRealCoordinate(_ coordinate: CLLocationCoordinate2D) {
        let defaults = UserDefaults.standard
        defaults.set(coordinate.latitude, forKey: realLatKey)
        defaults.set(coordinate.longitude, forKey: realLonKey)
    }

    private func activateSubscriptionOnce() {
        guard isRunning, !subscriptionActivated else { return }
        subscriptionActivated = true
        keepAlive?.activateLocationSubscription(forceRestart: true)
    }

    private func isUsableRealFix(_ location: CLLocation) -> Bool {
        let age = Date().timeIntervalSince(location.timestamp)
        guard age >= 0, age <= 20 else { return false }
        if let baseline = targetAtSessionStart {
            let cachedTarget = CLLocation(latitude: baseline.latitude, longitude: baseline.longitude)
            if location.distance(from: cachedTarget) < 30 {
                return false
            }
        }
        return true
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

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private func appendLog(_ text: String, isError: Bool = false) {
        let line = (isError ? "⚠️ " : "") + text
        logs.append(line)
        if logs.count > 120 {
            logs.removeFirst(logs.count - 120)
        }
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
            if self.pendingUserCenter && (status == .authorizedAlways || status == .authorizedWhenInUse) {
                self.recenterUserToken += 1
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let byAccessory = loc.sourceInformation?.isProducedByAccessory ?? false
        Task { @MainActor in
            if !self.isRunning {
                if !byAccessory {
                    self.realCoordinate = loc.coordinate
                    self.persistRealCoordinate(loc.coordinate)
                    self.hasFreshRealFix = true
                    self.recalculateDistance()
                    if self.isRestoringRealLocation {
                        self.isRestoringRealLocation = false
                        self.restoreRealLocationTask?.cancel()
                        self.restoreRealLocationTask = nil
                        self.userLocator.stopUpdatingLocation()
                        self.statusText = "已恢复真实定位"
                        self.showToast("已恢复真实定位")
                        self.appendLog("[stop] 已成功获取本机真实定位，缓存已清空")
                    }
                }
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
