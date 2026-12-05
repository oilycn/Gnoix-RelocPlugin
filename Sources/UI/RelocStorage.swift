import CoreLocation
import Foundation

// MARK: - Saved Location & History Models

struct RelocSavedLocation: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var subtitle: String = ""
    var note: String = ""
    var tag: String = "常用"
    var latitude: Double
    var longitude: Double
    var altitude: Double = 10.0
    var createdAt: Date = Date()

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static let defaultTags: [String] = ["常用", "公司", "家", "运动", "旅行", "其他"]
}

struct RelocHistoryItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var altitude: Double = 10.0
    var usedAt: Date = Date()

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

// MARK: - Persistent Store (Favorites, History, Saved Routes)

final class RelocDataStore {
    static let shared = RelocDataStore()

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }()
    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    private init() {}

    private var storageDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = base
            .appendingPathComponent("GnoixPlugins", isDirectory: true)
            .appendingPathComponent("Reloc", isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var favoritesURL: URL { storageDirectory.appendingPathComponent("favorites.json") }
    private var historyURL: URL { storageDirectory.appendingPathComponent("history.json") }
    private var routesURL: URL { storageDirectory.appendingPathComponent("routes.json") }

    func loadFavorites() -> [RelocSavedLocation] {
        load([RelocSavedLocation].self, from: favoritesURL) ?? []
    }

    func saveFavorites(_ items: [RelocSavedLocation]) {
        save(items, to: favoritesURL)
    }

    func loadHistory() -> [RelocHistoryItem] {
        load([RelocHistoryItem].self, from: historyURL) ?? []
    }

    func saveHistory(_ items: [RelocHistoryItem]) {
        save(items, to: historyURL)
    }

    func loadRoutes() -> [SavedRoute] {
        load([SavedRoute].self, from: routesURL) ?? []
    }

    func saveRoutes(_ items: [SavedRoute]) {
        save(items, to: routesURL)
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - GPX 1.0 / 1.1 Codec (Import & Export)

struct RelocGPXDocument {
    var name: String?
    var trackPoints: [RoutePoint]
    var waypoints: [RouteWaypoint]

    /// 优先返回轨迹点（trkpt / rtept），若为空则返回航点（wpt）。
    var bestRoutePoints: [RoutePoint] {
        if trackPoints.count >= 2 { return trackPoints }
        if waypoints.count >= 2 { return waypoints.map(\.routePoint) }
        return trackPoints.isEmpty ? waypoints.map(\.routePoint) : trackPoints
    }
}

enum RelocGPXError: LocalizedError {
    case unreadableFile
    case invalidXML(String)
    case noCoordinates

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "无法读取所选 GPX 文件"
        case .invalidXML(let detail):
            return "GPX 解析失败：\(detail)"
        case .noCoordinates:
            return "GPX 文件中未找到有效坐标点"
        }
    }
}

enum RelocGPXCodec {
    static func parse(url: URL) throws -> RelocGPXDocument {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        var readData: Data?
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { coordinatedURL in
            readData = try? Data(contentsOf: coordinatedURL)
        }
        let data = readData ?? (try? Data(contentsOf: url))
        guard let data, !data.isEmpty else {
            throw RelocGPXError.unreadableFile
        }
        return try parse(data: data, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(data: Data, fallbackName: String? = nil) throws -> RelocGPXDocument {
        let delegate = GPXParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "XML 格式无效"
            throw RelocGPXError.invalidXML(reason)
        }
        let doc = RelocGPXDocument(
            name: delegate.documentName ?? fallbackName,
            trackPoints: delegate.trackPoints,
            waypoints: delegate.waypoints
        )
        guard !doc.bestRoutePoints.isEmpty else {
            throw RelocGPXError.noCoordinates
        }
        return doc
    }

    static func exportGPX(name: String, points: [RoutePoint]) -> String {
        let safeName = xmlEscape(name.isEmpty ? "Gnoix Route" : name)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let timestamp = iso.string(from: Date())

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<gpx version=\"1.1\" creator=\"Gnoix RelocPlugin\" xmlns=\"http://www.topografix.com/GPX/1/1\">",
            "  <metadata>",
            "    <name>\(safeName)</name>",
            "    <time>\(timestamp)</time>",
            "  </metadata>",
            "  <trk>",
            "    <name>\(safeName)</name>",
            "    <trkseg>"
        ]
        for pt in points {
            lines.append(String(format: "      <trkpt lat=\"%.7f\" lon=\"%.7f\"><ele>%.1f</ele></trkpt>",
                                pt.latitude, pt.longitude, pt.altitude))
        }
        lines.append("    </trkseg>")
        lines.append("  </trk>")
        lines.append("</gpx>")
        return lines.joined(separator: "\n")
    }

    static func writeTemporaryGPX(name: String, points: [RoutePoint]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GnoixRelocGPX", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sanitized = name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = (sanitized.isEmpty ? "Gnoix_Route" : sanitized) + ".gpx"
        let url = dir.appendingPathComponent(filename)
        try Data(exportGPX(name: name, points: points).utf8).write(to: url, options: .atomic)
        return url
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private final class GPXParserDelegate: NSObject, XMLParserDelegate {
        private enum PointKind { case track, waypoint }

        var documentName: String?
        var trackPoints: [RoutePoint] = []
        var waypoints: [RouteWaypoint] = []

        private var activePointKind: PointKind?
        private var currentLat: Double?
        private var currentLon: Double?
        private var currentEle: Double = 10.0
        private var currentPointName: String?
        private var currentElementText = ""
        private var capturingName = false
        private var capturingEle = false

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let tag = elementName.lowercased()
            currentElementText = ""
            switch tag {
            case "trkpt", "rtept":
                if let latStr = attributeDict["lat"], let lonStr = attributeDict["lon"],
                   let lat = Double(latStr), let lon = Double(lonStr),
                   (-90...90).contains(lat), (-180...180).contains(lon) {
                    activePointKind = .track
                    currentLat = lat
                    currentLon = lon
                    currentEle = 10.0
                    currentPointName = nil
                }
            case "wpt":
                if let latStr = attributeDict["lat"], let lonStr = attributeDict["lon"],
                   let lat = Double(latStr), let lon = Double(lonStr),
                   (-90...90).contains(lat), (-180...180).contains(lon) {
                    activePointKind = .waypoint
                    currentLat = lat
                    currentLon = lon
                    currentEle = 10.0
                    currentPointName = nil
                }
            case "ele":
                capturingEle = true
            case "name":
                capturingName = true
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if capturingEle || capturingName {
                currentElementText += string
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let tag = elementName.lowercased()
            let trimmed = currentElementText.trimmingCharacters(in: .whitespacesAndNewlines)
            switch tag {
            case "ele":
                if let val = Double(trimmed), val.isFinite {
                    currentEle = min(50_000, max(-500, val))
                }
                capturingEle = false
            case "name":
                if !trimmed.isEmpty {
                    if activePointKind != nil {
                        currentPointName = trimmed
                    } else if documentName == nil {
                        documentName = trimmed
                    }
                }
                capturingName = false
            case "trkpt", "rtept":
                if activePointKind == .track, let lat = currentLat, let lon = currentLon {
                    trackPoints.append(RoutePoint(latitude: lat, longitude: lon, altitude: currentEle))
                }
                activePointKind = nil
                currentLat = nil
                currentLon = nil
            case "wpt":
                if activePointKind == .waypoint, let lat = currentLat, let lon = currentLon {
                    waypoints.append(RouteWaypoint(
                        name: currentPointName ?? "航点 \(waypoints.count + 1)",
                        latitude: lat,
                        longitude: lon,
                        altitude: currentEle
                    ))
                }
                activePointKind = nil
                currentLat = nil
                currentLon = nil
            default:
                break
            }
            currentElementText = ""
        }
    }
}
