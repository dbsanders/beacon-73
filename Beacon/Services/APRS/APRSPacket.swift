import CoreLocation
import Foundation

enum APRSApplicationIdentity {
    static let tocall = "APB730"
}

// The raw value is the number of minute digits omitted on each axis.
enum PositionPrecision: Int, Codable, CaseIterable, Sendable {
    case precise = 0, tenthMinute, minute, tenMinutes, degree

    var stepHundredths: Int {
        switch self {
        case .precise: 1
        case .tenthMinute: 10
        case .minute: 100
        case .tenMinutes: 1_000
        case .degree: 6_000
        }
    }

    // One minute of latitude corresponds to about one nautical mile.
    var nominalMeters: Double { Double(stepHundredths) * 1_852 / 100 }

    func title(in unit: AppSettings.Display.DistanceUnit) -> String {
        switch self {
        case .precise: String(localized: "Precise")
        case .tenthMinute: unit == .miles ? String(localized: "≈ 600 ft") : String(localized: "≈ 185 m")
        case .minute: unit == .miles ? String(localized: "≈ 1.2 mi") : String(localized: "≈ 1.85 km")
        case .tenMinutes: unit == .miles ? String(localized: "≈ 11.5 mi") : String(localized: "≈ 18.5 km")
        case .degree: unit == .miles ? String(localized: "≈ 69 mi") : String(localized: "≈ 111 km")
        }
    }

    // Select the containing interval before formatting. Rounding first could
    // move a fix into the next interval, especially at a degree boundary.
    private func lowerBound(_ value: Double, limit: Int) -> Int {
        let stepsPerDegree = 6_000 / stepHundredths
        let index = min(Int(abs(value) * Double(stepsPerDegree)), limit * stepsPerDegree - 1)
        return index * stepHundredths
    }

    func center(for coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard self != .precise else { return coordinate }
        func midpoint(_ value: Double, limit: Int) -> Double {
            let center = Double(lowerBound(value, limit: limit) + stepHundredths / 2) / 6_000
            return value < 0 ? -center : center
        }
        return .init(latitude: midpoint(coordinate.latitude, limit: 90),
                     longitude: midpoint(coordinate.longitude, limit: 180))
    }

    fileprivate func field(_ value: Double, latitude: Bool) -> String {
        let hemisphere = latitude ? (value < 0 ? "S" : "N") : (value < 0 ? "W" : "E")
        let total = self == .precise
            ? Int((abs(value) * 6_000).rounded())
            : lowerBound(value, limit: latitude ? 90 : 180)
        let degrees = String(format: latitude ? "%02d" : "%03d", total / 6_000)
        var minutes = Array(String(format: "%02d.%02d", total % 6_000 / 100, total % 100))
        for index in [4, 3, 1, 0].prefix(rawValue) {
            minutes[index] = " "
        }
        return degrees + String(minutes) + hemisphere
    }
}

struct APRSPacket: Equatable {
    let source: String
    let destination: String
    let path: String
    let information: String

    var tnc2: String { "\(source)>\(destination),\(path):\(information)" }

    static func position(
        callsign: String,
        location: CLLocation,
        symbol: String,
        comment: String,
        precision: PositionPrecision = .precise,
        transmitSpeedAndHeading: Bool = true
    ) -> APRSPacket {
        let latitude = precision.field(location.coordinate.latitude, latitude: true)
        let longitude = precision.field(location.coordinate.longitude, latitude: false)
        let motion = transmitSpeedAndHeading ? courseAndSpeed(location) : ""
        let selection = APRSSymbolCatalog.selection(from: symbol)
        let information = "!\(latitude)\(selection.table.rawValue)\(longitude)\(selection.code)\(motion)\(comment)"
        return APRSPacket(
            source: callsign,
            destination: APRSApplicationIdentity.tocall,
            path: "TCPIP*",
            information: information
        )
    }

    private static func courseAndSpeed(_ location: CLLocation) -> String {
        guard location.course >= 0, location.speed >= 0 else { return "" }
        let course = Int(location.course.rounded()).clamped(to: 0...360)
        let knots = Int((location.speed * 1.94384).rounded()).clamped(to: 0...999)
        return String(format: "%03d/%03d", course, knots)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
