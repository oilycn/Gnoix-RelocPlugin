import CoreLocation
import MapKit
import SwiftUI

struct RelocMapPicker: UIViewRepresentable {
    @Binding var coordinate: CLLocationCoordinate2D
    var onPick: (CLLocationCoordinate2D) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        context.coordinator.mapView = map
        context.coordinator.setCenter(coordinate, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.setCenter(coordinate, animated: true)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        private let pin = MKPointAnnotation()
        private var lastCoordinate: CLLocationCoordinate2D?
        private let onPick: (CLLocationCoordinate2D) -> Void

        init(onPick: @escaping (CLLocationCoordinate2D) -> Void) {
            self.onPick = onPick
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = mapView else { return }
            let point = gesture.location(in: map)
            let mapCoordinate = map.convert(point, toCoordinateFrom: map)
            onPick(mapCoordinate)
        }

        func setCenter(_ wgs: CLLocationCoordinate2D, animated: Bool) {
            guard let map = mapView else { return }
            let display = CoordinateTransform.isInMainlandChina(lat: wgs.latitude, lon: wgs.longitude)
                ? CoordinateTransform.wgs84ToGCJ02(lat: wgs.latitude, lon: wgs.longitude)
                : wgs

            pin.coordinate = display
            if pin.title == nil {
                pin.title = "目标位置"
                map.addAnnotation(pin)
            }

            let changed = lastCoordinate.map {
                abs($0.latitude - wgs.latitude) > 0.000001 || abs($0.longitude - wgs.longitude) > 0.000001
            } ?? true
            lastCoordinate = wgs
            guard changed else { return }

            let region = MKCoordinateRegion(
                center: display,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )
            map.setRegion(region, animated: animated)
        }
    }
}
