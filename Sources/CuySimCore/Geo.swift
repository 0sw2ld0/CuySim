import Foundation

public struct Coordinate: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Acepta "-12.0464, -77.0428".
    public init?(_ text: String) {
        let parts = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let lat = parts[0], let lon = parts[1] else { return nil }
        self.init(latitude: lat, longitude: lon)
    }

    /// Siempre con punto decimal, sea cual sea el idioma del Mac.
    public var simctl: String {
        String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }

    /// Desplaza el punto en metros hacia el este y el norte.
    public func moved(east: Double, north: Double) -> Coordinate {
        let metersPerDegree = 111_320.0
        let lat = min(max(latitude + north / metersPerDegree, -89.9), 89.9)
        var lon = longitude + east / (metersPerDegree * cos(latitude * .pi / 180))
        if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
        return Coordinate(latitude: lat, longitude: lon) ?? self
    }
}

public enum GPX {
    /// Lee los puntos de una ruta; si el archivo no trae ruta, usa sus puntos sueltos.
    public static func parse(_ data: Data) throws -> [Coordinate] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw SimctlError(L("El archivo GPX no es válido.", "Invalid GPX file.")) }
        let points = reader.track.isEmpty ? reader.waypoints : reader.track
        guard !points.isEmpty else { throw SimctlError(L("El archivo GPX no tiene puntos.", "The GPX file has no points.")) }
        return points
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var track: [Coordinate] = []
        var waypoints: [Coordinate] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard ["trkpt", "rtept", "wpt"].contains(name),
                  let lat = attributes["lat"].flatMap(Double.init),
                  let lon = attributes["lon"].flatMap(Double.init),
                  let point = Coordinate(latitude: lat, longitude: lon) else { return }
            if name == "wpt" { waypoints.append(point) } else { track.append(point) }
        }
    }
}
