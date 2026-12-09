import ActivityKit
import Foundation

/// Server URL written into Info.plist by the esign-server when it signs this app.
enum Server {
    static let base: URL? = {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "ESServer") as? String, s.hasPrefix("https://") else { return nil }
        return URL(string: s)
    }()

    static func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        guard let base else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: URL(string: path, relativeTo: base)!)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    static func post(_ path: String, _ body: [String: String] = [:]) async throws -> Data {
        guard let base else { throw URLError(.badURL) }
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        return try await URLSession.shared.data(for: r).0
    }
}

extension Server {
    /// POST with an arbitrary Encodable body; returns status code and body (callers show the server's {"error"} text).
    static func postJSON<B: Encodable>(_ path: String, _ body: B) async throws -> (Int, Data) {
        guard let base else { throw URLError(.badURL) }
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
}

extension Server {
    /// POST /api/sources {add}: one German result line, and whether everything was added.
    static func addSources(_ text: String) async throws -> (text: String, ok: Bool) {
        struct R: Decodable { struct Bad: Decodable { var url: String; var why: String }; var bad: [Bad] }
        struct E: Decodable { var error: String? }
        let (code, d) = try await postJSON("/api/sources", ["add": text])
        guard (200..<300).contains(code), let r = try? JSONDecoder().decode(R.self, from: d) else {
            return ((try? JSONDecoder().decode(E.self, from: d))?.error ?? "Fehler \(code)", false)
        }
        var m = "\(text.split(whereSeparator: \.isWhitespace).count - r.bad.count) hinzugefügt"
        if !r.bad.isEmpty { m += ", \(r.bad.count) übersprungen (" + Array(Set(r.bad.map(\.why))).sorted().joined(separator: ", ") + ")" }
        return (m, r.bad.isEmpty)
    }
}

/// Live Activity for a server job; the server starts and ends it by push (attributes-type "JobAttributes").
struct JobAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var state: String
    }
    var name: String
}

struct WidgetInfo: Decodable {
    struct Weather: Decodable { var temp: Int; var code: String; var high: Int; var low: Int; var rain: Int }
    var days: Int?
    var apps: Int
    var updates: Int
    var running: [String]
    var weather: Weather?
}

/// Apple Weather condition code -> SF Symbol.
func weatherSymbol(_ code: String) -> String {
    switch code {
    case "Clear", "MostlyClear", "Hot": return "sun.max.fill"
    case "PartlyCloudy": return "cloud.sun.fill"
    case "Cloudy", "MostlyCloudy": return "cloud.fill"
    case "Foggy", "Haze", "Smoky": return "cloud.fog.fill"
    case "Drizzle", "Rain", "HeavyRain", "SunShowers": return "cloud.rain.fill"
    case "Thunderstorms", "ScatteredThunderstorms", "IsolatedThunderstorms", "StrongStorms": return "cloud.bolt.rain.fill"
    case "Snow", "HeavySnow", "Flurries", "Sleet", "FreezingRain", "WintryMix", "Blizzard", "BlowingSnow": return "cloud.snow.fill"
    case "Windy", "Breezy": return "wind"
    default: return "cloud.fill"
    }
}
