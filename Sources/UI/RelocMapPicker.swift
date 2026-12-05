import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// 增强版全屏地图组件：支持目标图钉、路线折线与途经点标注、地图样式切换、路线视角适配，以及手绘轨迹实时画笔层。
struct RelocMapPicker: UIViewRepresentable {
    @Binding var coordinate: CLLocationCoordinate2D
    var mapStyle: RelocMapStyle = .standard
    var isRunning: Bool = false
    var isAccessoryLocked: Bool = false
    var routePoints: [RoutePoint] = []
    var routeWaypoints: [RouteWaypoint] = []
    var isFreehandDrawing: Bool = false
    var recenterTargetToken: Int = 0
    var recenterUserToken: Int = 0
    var fitRouteToken: Int = 0
    var userFallbackWGS84: CLLocationCoordinate2D? = nil
    var onPick: (CLLocationCoordinate2D) -> Void
    var onFreehandStroke: ([CLLocationCoordinate2D]) -> Void = { _ in }

    func makeUIView(context: Context) -> RelocMapContainerView {
        let container = RelocMapContainerView()
        let map = container.mapView
        map.delegate = context.coordinator
        // 启动前不默认开启 showsUserLocation，避免提前唤醒内置 GPS/Wi-Fi 污染 locationd 融合缓存
        map.showsUserLocation = isRunning
        map.showsCompass = true
        map.showsScale = false
        map.mapType = mapStyle.mkMapType
        map.pointOfInterestFilter = .includingAll

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)

        container.onStrokeFinished = { [weak coordinator = context.coordinator] screenPoints in
            guard let coordinator, let mapView = coordinator.mapView else { return }
            let coords = screenPoints.map { mapView.convert($0, toCoordinateFrom: mapView) }
            coordinator.onFreehandStroke(coords)
        }

        context.coordinator.mapView = map
        context.coordinator.updatePin(wgs: coordinate, isRunning: isRunning, isLocked: isAccessoryLocked, recenter: true, resetSpan: true, animated: false)
        return container
    }

    func updateUIView(_ container: RelocMapContainerView, context: Context) {
        let map = container.mapView
        let coordinator = context.coordinator
        coordinator.onPick = onPick
        coordinator.onFreehandStroke = onFreehandStroke

        if map.mapType != mapStyle.mkMapType {
            map.mapType = mapStyle.mkMapType
        }
        if isRunning && !map.showsUserLocation {
            map.showsUserLocation = true
        }
        container.setFreehandEnabled(isFreehandDrawing)

        // 更新轨迹折线与途经点
        coordinator.updateRoute(points: routePoints, waypoints: routeWaypoints)

        let forceTarget = recenterTargetToken != coordinator.lastRecenterTargetToken
        let forceUser = recenterUserToken != coordinator.lastRecenterUserToken
        let forceFitRoute = fitRouteToken != coordinator.lastFitRouteToken
        coordinator.lastRecenterTargetToken = recenterTargetToken
        coordinator.lastRecenterUserToken = recenterUserToken
        coordinator.lastFitRouteToken = fitRouteToken

        if forceFitRoute {
            coordinator.fitRoute(points: routePoints)
            coordinator.updatePin(wgs: coordinate, isRunning: isRunning, isLocked: isAccessoryLocked, recenter: false, resetSpan: false, animated: false)
            return
        }

        if forceUser {
            map.showsUserLocation = true
            coordinator.centerOnUserLocation(fallbackWGS84: userFallbackWGS84)
            coordinator.updatePin(wgs: coordinate, isRunning: isRunning, isLocked: isAccessoryLocked, recenter: false, resetSpan: false, animated: false)
            return
        }

        coordinator.updatePin(
            wgs: coordinate,
            isRunning: isRunning,
            isLocked: isAccessoryLocked,
            recenter: forceTarget || coordinator.shouldAutoCenter(for: coordinate),
            resetSpan: forceTarget,
            animated: true
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onFreehandStroke: onFreehandStroke)
    }

    // MARK: - Container View with Freehand Stroke Overlay

    final class RelocMapContainerView: UIView {
        let mapView = MKMapView()
        private let drawOverlay = FreehandDrawingOverlayView()
        var onStrokeFinished: (([CGPoint]) -> Void)? {
            didSet { drawOverlay.onStrokeFinished = onStrokeFinished }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            mapView.translatesAutoresizingMaskIntoConstraints = false
            drawOverlay.translatesAutoresizingMaskIntoConstraints = false
            drawOverlay.isHidden = true
            drawOverlay.isUserInteractionEnabled = false

            addSubview(mapView)
            addSubview(drawOverlay)

            NSLayoutConstraint.activate([
                mapView.topAnchor.constraint(equalTo: topAnchor),
                mapView.leadingAnchor.constraint(equalTo: leadingAnchor),
                mapView.trailingAnchor.constraint(equalTo: trailingAnchor),
                mapView.bottomAnchor.constraint(equalTo: bottomAnchor),
                drawOverlay.topAnchor.constraint(equalTo: topAnchor),
                drawOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
                drawOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
                drawOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func setFreehandEnabled(_ enabled: Bool) {
            drawOverlay.isHidden = !enabled
            drawOverlay.isUserInteractionEnabled = enabled
            mapView.isScrollEnabled = !enabled
            mapView.isRotateEnabled = !enabled
            if !enabled {
                drawOverlay.clearPreview()
            }
        }
    }

    private final class FreehandDrawingOverlayView: UIView {
        var onStrokeFinished: (([CGPoint]) -> Void)?
        private let shapeLayer = CAShapeLayer()
        private var strokePoints: [CGPoint] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            shapeLayer.strokeColor = UIColor.systemBlue.cgColor
            shapeLayer.fillColor = UIColor.clear.cgColor
            shapeLayer.lineWidth = 4.5
            shapeLayer.lineCap = .round
            shapeLayer.lineJoin = .round
            shapeLayer.shadowColor = UIColor.systemBlue.cgColor
            shapeLayer.shadowOpacity = 0.35
            shapeLayer.shadowRadius = 4
            shapeLayer.shadowOffset = .zero
            layer.addSublayer(shapeLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func clearPreview() {
            strokePoints.removeAll()
            shapeLayer.path = nil
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let pt = touches.first?.location(in: self) else { return }
            strokePoints = [pt]
            redrawPath()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let pt = touches.first?.location(in: self) else { return }
            if let last = strokePoints.last, hypot(pt.x - last.x, pt.y - last.y) < 4 { return }
            strokePoints.append(pt)
            redrawPath()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let pt = touches.first?.location(in: self) {
                strokePoints.append(pt)
            }
            let finished = strokePoints
            clearPreview()
            if finished.count >= 2 {
                onStrokeFinished?(finished)
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            clearPreview()
        }

        private func redrawPath() {
            let path = UIBezierPath()
            guard let first = strokePoints.first else {
                shapeLayer.path = nil
                return
            }
            path.move(to: first)
            for pt in strokePoints.dropFirst() {
                path.addLine(to: pt)
            }
            shapeLayer.path = path.cgPath
        }
    }

    // MARK: - Custom Annotations

    final class TargetPinAnnotation: NSObject, MKAnnotation {
        dynamic var coordinate: CLLocationCoordinate2D
        var title: String? = "目标位置"

        init(coordinate: CLLocationCoordinate2D) {
            self.coordinate = coordinate
        }
    }

    final class WaypointAnnotation: NSObject, MKAnnotation {
        enum Role { case start, middle(Int), end }
        dynamic var coordinate: CLLocationCoordinate2D
        let role: Role
        var title: String?

        init(coordinate: CLLocationCoordinate2D, role: Role, title: String?) {
            self.coordinate = coordinate
            self.role = role
            self.title = title
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        private var targetPin: TargetPinAnnotation?
        private var waypointAnnotations: [WaypointAnnotation] = []
        private var routeOverlay: MKPolyline?
        private var lastRouteSignature: Int = 0
        private var lastCoordinate: CLLocationCoordinate2D?
        private var lastIsRunning = false
        private var lastIsLocked = false
        private var lastPickedByTap = false
        var lastRecenterTargetToken = 0
        var lastRecenterUserToken = 0
        var lastFitRouteToken = 0
        private var lastAutoCenterAt: TimeInterval = 0
        var onPick: (CLLocationCoordinate2D) -> Void
        var onFreehandStroke: ([CLLocationCoordinate2D]) -> Void

        init(
            onPick: @escaping (CLLocationCoordinate2D) -> Void,
            onFreehandStroke: @escaping ([CLLocationCoordinate2D]) -> Void
        ) {
            self.onPick = onPick
            self.onFreehandStroke = onFreehandStroke
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = mapView else { return }
            let point = gesture.location(in: map)
            let mapCoordinate = map.convert(point, toCoordinateFrom: map)
            lastPickedByTap = true
            onPick(mapCoordinate)
        }

        func shouldAutoCenter(for wgs: CLLocationCoordinate2D) -> Bool {
            let changed = lastCoordinate.map {
                abs($0.latitude - wgs.latitude) > 0.000001 || abs($0.longitude - wgs.longitude) > 0.000001
            } ?? true
            guard changed else { return false }
            if lastPickedByTap {
                lastPickedByTap = false
                return false
            }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastAutoCenterAt > 1.2 else { return false }
            lastAutoCenterAt = now
            return true
        }

        func updatePin(wgs: CLLocationCoordinate2D, isRunning: Bool, isLocked: Bool, recenter: Bool, resetSpan: Bool, animated: Bool) {
            guard let map = mapView else { return }
            let display = toDisplayCoordinate(wgs)
            let stateChanged = (isRunning != lastIsRunning) || (isLocked != lastIsLocked)
            lastIsRunning = isRunning
            lastIsLocked = isLocked

            if let existing = targetPin {
                existing.coordinate = display
                if stateChanged, let view = map.view(for: existing) as? MKMarkerAnnotationView {
                    applyTargetMarkerStyle(view, isRunning: isRunning, isLocked: isLocked)
                }
            } else {
                let pin = TargetPinAnnotation(coordinate: display)
                targetPin = pin
                map.addAnnotation(pin)
            }
            lastCoordinate = wgs

            guard recenter else { return }
            let span = resetSpan
                ? MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
                : map.region.span
            let region = MKCoordinateRegion(center: display, span: span)
            map.setRegion(region, animated: animated)
        }

        func updateRoute(points: [RoutePoint], waypoints: [RouteWaypoint]) {
            guard let map = mapView else { return }
            var hasher = Hasher()
            hasher.combine(points.count)
            if let first = points.first {
                hasher.combine(Int(first.latitude * 1e5))
                hasher.combine(Int(first.longitude * 1e5))
            }
            if let last = points.last {
                hasher.combine(Int(last.latitude * 1e5))
                hasher.combine(Int(last.longitude * 1e5))
            }
            hasher.combine(waypoints.count)
            let sig = hasher.finalize()
            guard sig != lastRouteSignature else { return }
            lastRouteSignature = sig

            if let old = routeOverlay {
                map.removeOverlay(old)
                routeOverlay = nil
            }
            if !waypointAnnotations.isEmpty {
                map.removeAnnotations(waypointAnnotations)
                waypointAnnotations = []
            }

            if points.count >= 2 {
                var displayCoords = points.map { toDisplayCoordinate($0.coordinate) }
                let polyline = MKPolyline(coordinates: &displayCoords, count: displayCoords.count)
                routeOverlay = polyline
                map.addOverlay(polyline, level: .aboveRoads)
            }

            // 显示起点 / 途经点 / 终点
            if !waypoints.isEmpty {
                for (idx, wp) in waypoints.enumerated() {
                    let role: WaypointAnnotation.Role
                    if idx == 0 {
                        role = .start
                    } else if idx == waypoints.count - 1 && waypoints.count >= 2 {
                        role = .end
                    } else {
                        role = .middle(idx + 1)
                    }
                    let ann = WaypointAnnotation(
                        coordinate: toDisplayCoordinate(wp.coordinate),
                        role: role,
                        title: wp.name
                    )
                    waypointAnnotations.append(ann)
                }
            } else if points.count >= 2, let first = points.first, let last = points.last {
                waypointAnnotations.append(
                    WaypointAnnotation(coordinate: toDisplayCoordinate(first.coordinate), role: .start, title: "起点")
                )
                if RouteGeometry.distanceMeters(from: first, to: last) > 25 {
                    waypointAnnotations.append(
                        WaypointAnnotation(coordinate: toDisplayCoordinate(last.coordinate), role: .end, title: "终点")
                    )
                }
            }
            if !waypointAnnotations.isEmpty {
                map.addAnnotations(waypointAnnotations)
            }
        }

        func fitRoute(points: [RoutePoint]) {
            guard let map = mapView, points.count >= 2 else { return }
            var displayCoords = points.map { toDisplayCoordinate($0.coordinate) }
            let polyline = MKPolyline(coordinates: &displayCoords, count: displayCoords.count)
            let rect = polyline.boundingMapRect
            guard !rect.isNull, rect.size.width > 0 || rect.size.height > 0 else { return }
            let insets = UIEdgeInsets(top: 120, left: 48, bottom: 260, right: 48)
            map.setVisibleMapRect(rect, edgePadding: insets, animated: true)
        }

        func centerOnUserLocation(fallbackWGS84: CLLocationCoordinate2D?) {
            guard let map = mapView else { return }
            let center: CLLocationCoordinate2D?
            if let userLoc = map.userLocation.location,
               CLLocationCoordinate2DIsValid(userLoc.coordinate),
               (abs(userLoc.coordinate.latitude) > 0.0001 || abs(userLoc.coordinate.longitude) > 0.0001) {
                center = userLoc.coordinate
            } else if let fallbackWGS84 {
                center = toDisplayCoordinate(fallbackWGS84)
            } else {
                center = nil
            }
            guard let target = center else { return }
            let region = MKCoordinateRegion(
                center: target,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )
            map.setRegion(region, animated: true)
        }

        private func toDisplayCoordinate(_ wgs: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
            CoordinateTransform.isInMainlandChina(lat: wgs.latitude, lon: wgs.longitude)
                ? CoordinateTransform.wgs84ToGCJ02(lat: wgs.latitude, lon: wgs.longitude)
                : wgs
        }

        private func applyTargetMarkerStyle(_ view: MKMarkerAnnotationView, isRunning: Bool, isLocked: Bool) {
            if isRunning && isLocked {
                view.markerTintColor = .systemGreen
                view.glyphImage = UIImage(systemName: "location.fill")
            } else if isRunning {
                view.markerTintColor = .systemOrange
                view.glyphImage = UIImage(systemName: "antenna.radiowaves.left.and.right")
            } else {
                view.markerTintColor = .systemBlue
                view.glyphImage = UIImage(systemName: "mappin")
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.88)
                renderer.lineWidth = 5.0
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            if let target = annotation as? TargetPinAnnotation {
                let id = "reloc.target.pin"
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                    ?? MKMarkerAnnotationView(annotation: target, reuseIdentifier: id)
                view.annotation = target
                view.canShowCallout = false
                view.displayPriority = .required
                applyTargetMarkerStyle(view, isRunning: lastIsRunning, isLocked: lastIsLocked)
                return view
            }

            if let wp = annotation as? WaypointAnnotation {
                let id = "reloc.waypoint.pin"
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                    ?? MKMarkerAnnotationView(annotation: wp, reuseIdentifier: id)
                view.annotation = wp
                view.canShowCallout = false
                view.displayPriority = .defaultHigh
                switch wp.role {
                case .start:
                    view.markerTintColor = .systemGreen
                    view.glyphText = "起"
                case .end:
                    view.markerTintColor = .systemRed
                    view.glyphText = "终"
                case .middle(let num):
                    view.markerTintColor = .systemIndigo
                    view.glyphText = "\(num)"
                }
                return view
            }

            return nil
        }
    }
}
