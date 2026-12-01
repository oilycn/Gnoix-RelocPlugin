import CoreLocation
import MapKit
import SwiftUI

struct RelocMapPicker: UIViewRepresentable {
    @Binding var coordinate: CLLocationCoordinate2D
    /// 递增该计数器可将地图视角重新居中到目标位置（带默认缩放）
    var recenterTargetToken: Int = 0
    /// 递增该计数器可将地图视角移动到当前位置（蓝点）
    var recenterUserToken: Int = 0
    /// 当无法从地图蓝点获取用户位置时的回退坐标（WGS-84）
    var userFallbackWGS84: CLLocationCoordinate2D? = nil
    var onPick: (CLLocationCoordinate2D) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        context.coordinator.mapView = map
        context.coordinator.updatePin(wgs: coordinate, recenter: true, resetSpan: true, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        let forceTarget = recenterTargetToken != coordinator.lastRecenterTargetToken
        let forceUser = recenterUserToken != coordinator.lastRecenterUserToken
        coordinator.lastRecenterTargetToken = recenterTargetToken
        coordinator.lastRecenterUserToken = recenterUserToken

        if forceUser {
            coordinator.centerOnUserLocation(fallbackWGS84: userFallbackWGS84)
            coordinator.updatePin(wgs: coordinate, recenter: false, resetSpan: false, animated: false)
            return
        }

        coordinator.updatePin(
            wgs: coordinate,
            recenter: forceTarget || coordinator.shouldAutoCenter(for: coordinate),
            resetSpan: forceTarget,
            animated: true
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        private let pin = MKPointAnnotation()
        private var lastCoordinate: CLLocationCoordinate2D?
        private var lastPickedByTap = false
        var lastRecenterTargetToken = 0
        var lastRecenterUserToken = 0
        private let onPick: (CLLocationCoordinate2D) -> Void

        init(onPick: @escaping (CLLocationCoordinate2D) -> Void) {
            self.onPick = onPick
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
                // 用户直接点击地图选点时，不强制拉回默认缩放，保持当前视角体验更流畅
                lastPickedByTap = false
                return false
            }
            return true
        }

        func updatePin(wgs: CLLocationCoordinate2D, recenter: Bool, resetSpan: Bool, animated: Bool) {
            guard let map = mapView else { return }
            let display = toDisplayCoordinate(wgs)

            pin.coordinate = display
            if pin.title == nil {
                pin.title = "目标位置"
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
    }
}
