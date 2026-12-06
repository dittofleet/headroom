import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package enum HTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        // Already so on Linux, where it can't be set.
        #if canImport(Darwin)
        config.waitsForConnectivity = false
        #endif
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    /// Requests carry a bearer token, and URLSession would replay it to
    /// wherever a redirect points. None of the endpoints redirect, so refuse:
    /// the 3xx then surfaces as an ordinary HTTP failure.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    /// GET returning the body on 200, or a failure that carries the server's
    /// retry-after when it sent one. `authHint` is the message for a 401 or
    /// 403.
    package static func get(_ url: URL, headers: [String: String], authHint: String) async -> Result<Data, FetchFailure> {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return await send(request, authHint: authHint)
    }

    /// POST a JSON body, with the same outcomes as `get`.
    package static func post(_ url: URL, json: [String: Any], authHint: String) async -> Result<Data, FetchFailure> {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        return await send(request, authHint: authHint)
    }

    /// POST a form body, for the token endpoints that take no JSON.
    package static func post(_ url: URL, form: [(String, String)], authHint: String) async -> Result<Data, FetchFailure> {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncoded(form).utf8)
        return await send(request, authHint: authHint)
    }

    /// `application/x-www-form-urlencoded`, which leaves fewer characters
    /// bare than a URL query does.
    static func formEncoded(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func escape(_ string: String) -> String {
            string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
        }
        return pairs.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }

    private static func send(_ request: URLRequest, authHint: String) async -> Result<Data, FetchFailure> {
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse
        else { return .failure(FetchFailure("Offline")) }
        let status = http.statusCode
        switch status {
        case 200:
            return .success(data)
        case 401, 403:
            return .failure(FetchFailure(authHint, status: status, body: data))
        default:
            let retryAfter = http.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init)
            let what = status == 429 ? "Rate limited" : "HTTP \(status)"
            return .failure(FetchFailure(what, retryAfter: retryAfter.flatMap { $0 > 0 ? $0 : nil }, status: status, body: data))
        }
    }
}

package enum Parse {
    /// The claims of a JWT, unverified: they only say which account and
    /// until when, and the server checks the token itself.
    package static func jwtClaims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        return Data(base64Encoded: payload).flatMap(Parse.object)
    }

    private static let iso = ISO8601DateFormatter()

    /// ISO 8601 with any number of fractional digits, which
    /// ISO8601DateFormatter does not reliably accept. The epoch, like
    /// `epochDate`'s zero, stands for no date.
    package static func isoDate(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        let trimmed = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return iso.date(from: trimmed).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }

    package static func epochDate(_ value: Any?) -> Date? {
        guard let seconds = number(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    package static func number(_ value: Any?) -> Double? {
        // NSNumber also wraps JSON booleans, as a char, and a bool is never
        // a percentage. Not `is Bool`, which also matches 0 and 1 on Linux.
        guard let number = value as? NSNumber, String(cString: number.objCType) != "c" else { return nil }
        return number.doubleValue
    }

    package static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
