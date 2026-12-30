import Foundation

/// A nearby place name, never an address or an assertion that a point is inside
/// a city's boundaries. Only the public index is cached. No photo data is kept.
struct OfflineCityLookup: Sendable {
    private static let bundled: Self? = {
        guard let url = Bundle.module.url(forResource: "NearbyCities", withExtension: "dat", subdirectory: "Resources"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return Self(data: data)
    }()

    static func nearby(latitude: Double?, longitude: Double?) -> String? {
        guard let latitude, let longitude,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return bundled?.nearest(latitude: latitude, longitude: longitude)
    }

    // Scripts/generate_nearby_cities.py writes a 16-byte header, fixed-size
    // records sorted south to north and a separate UTF-8 name table.
    private let data: Data
    private let count: Int
    private let names: Int
    private static let header = 16
    private static let stride = 16
    private static let scale = 100_000.0
    private static let maximumRadius = 10

    init?(data: Data) {
        guard data.count >= Self.header, data.starts(with: "C84GEO01".utf8) else { return nil }
        let (count, length) = data.withUnsafeBytes { bytes in
            (Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self))),
             Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self))))
        }
        let names = Self.header + count * Self.stride
        guard count > 0, length > 0, names + length == data.count else { return nil }
        self.data = data
        self.count = count
        self.names = names
    }

    func nearest(latitude: Double, longitude: Double, locale: Locale = .current) -> String? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> String? in
            // The header bounds every fixed-width read below. Decode only the
            // winning name, after separately checking its relative offset.
            func degrees(at offset: Int) -> Double {
                Double(Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self))) / Self.scale
            }
            let span = Double(Self.maximumRadius) / 110 // degrees of latitude, rounded outwards
            var low = 0, high = count
            while low < high {
                let middle = (low + high) / 2
                if degrees(at: Self.header + middle * Self.stride) < latitude - span {
                    low = middle + 1
                } else {
                    high = middle
                }
            }

            // Haversine distance handles both the date line and high latitudes.
            let radians = Double.pi / 180
            let cosine = cos(latitude * radians)
            var best = Double.infinity, winner: Int?
            for row in low..<count {
                let offset = Self.header + row * Self.stride
                let lat = degrees(at: offset)
                if lat > latitude + span { break }
                let lon = degrees(at: offset + 4)
                guard abs(lat) <= 90, abs(lon) <= 180 else { continue }
                let dy = sin((lat - latitude) * radians / 2)
                let dx = sin((lon - longitude) * radians / 2)
                let distance = dy * dy + cosine * cos(lat * radians) * dx * dx
                if distance < best {
                    best = distance
                    winner = offset
                }
            }
            guard let winner else { return nil }
            let radius = Int(bytes[winner + 13])
            guard (1...Self.maximumRadius).contains(radius),
                  2 * 6371 * asin(sqrt(min(1, best))) <= Double(radius) else { return nil }

            let start = names + Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: winner + 8, as: UInt32.self)))
            let end = start + Int(bytes[winner + 12])
            guard start < end, end <= bytes.count,
                  let name = String(bytes: bytes[start..<end], encoding: .utf8),
                  let country = String(bytes: bytes[(winner + 14)..<(winner + 16)], encoding: .ascii) else { return nil }
            // US labels already include their state. Localize country names
            // offline and avoid repeating a city-state's name.
            if country == "US" { return name }
            let region = locale.localizedString(forRegionCode: country) ?? country
            return region == name ? name : "\(name), \(region)"
        }
    }
}
