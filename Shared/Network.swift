import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum DataError: LocalizedError {
    case http(Int), format, empty

    var errorDescription: String? {
        switch self {
        case .http(let code): return "Server antwortet mit Fehler \(code)"
        case .format: return "Antwort nicht lesbar"
        case .empty: return "Keine Daten für diesen Ort"
        }
    }
}

enum HTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = ["User-Agent": "Himmel-iOS (private Wetter-App)"]
        return URLSession(configuration: config)
    }()

    /// Ein zweiter Versuch bei Netz- und Serverfehlern. Fehler 4xx werden nicht wiederholt.
    static func get(_ url: URL) async throws -> Data {
        do {
            return try await once(url)
        } catch let error as DataError {
            if case .http(let code) = error, code < 500 { throw error }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw error }
        }
        try await Task.sleep(nanoseconds: 700_000_000)
        return try await once(url)
    }

    private static func once(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw DataError.http(code) }
        return data
    }

    static func url(_ base: String, _ query: [(String, String)]) -> URL {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        // „+“ in Zeitangaben würde sonst als Leerzeichen gelesen.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}

/// Liest JSON nachsichtig: Fehlende oder leere Felder werden zu nil statt zu einem Fehler.
struct JSON {
    var raw: Any?

    init(_ raw: Any?) { self.raw = raw }

    init(data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw DataError.format }
        raw = object
    }

    subscript(key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }
    var array: [JSON] { (raw as? [Any])?.map { JSON($0) } ?? [] }
    var double: Double? { raw is NSNull ? nil : (raw as? NSNumber)?.doubleValue }
    var int: Int? { double.map { Int($0) } }
    var string: String? { raw as? String }
    var date: Date? { string.flatMap { ISO8601DateFormatter().date(from: $0) } }
    var exists: Bool { raw != nil && !(raw is NSNull) }
}
