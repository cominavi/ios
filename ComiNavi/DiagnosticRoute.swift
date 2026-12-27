import Foundation
import Sentry

/// Uses the same operation IDs as the server. Values at template positions
/// never reach the transport, including short numbers and dictionary words.
struct DiagnosticRoute: Sendable {
    let method: String
    let path: String
    let operation: String
    private let parts: [Substring]

    init(method: String, path: String, operation: String) {
        self.method = method
        self.path = path
        self.operation = operation
        parts = path.split(separator: "/")
    }

    static func match(_ url: URL, method: String? = nil) -> DiagnosticRoute? {
        guard FirstPartyRedirect.allowed(url) else { return nil }
        let parts = url.path(percentEncoded: true).split(separator: "/")
        return all.first { route in
            (method == nil || route.method == method) && parts.count == route.parts.count &&
                zip(route.parts, parts).allSatisfy { $0.hasPrefix("{") || $0 == $1 }
        }
    }
}

final class FirstPartyRedirect: NSObject, URLSessionTaskDelegate {
    static let shared = FirstPartyRedirect()
    static let pattern = #"^https://cominavi\.net(?::443)?/"#

    static func allowed(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "https" && url.host == "cominavi.net"
            && (url.port ?? 443) == 443 && url.user == nil && url.password == nil
    }

    static func sanitized(_ request: URLRequest) -> URLRequest {
        guard !allowed(request.url) else { return request }
        var request = request
        for name in ["sentry-trace", "baggage", "traceparent", "tracestate"] {
            request.setValue(nil, forHTTPHeaderField: name)
        }
        return request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        Self.sanitized(request)
    }
}

/// The SDK still owns the HTTP child and propagation headers. This sibling
/// supplies the generated operation and request policy on a sampled trace.
final class APIObservation: @unchecked Sendable {
    private var span: (any Span)?
    init(_ request: URLRequest, retry: Bool) {
        guard Telemetry.shared.active, let url = request.url,
              let route = DiagnosticRoute.match(url, method: request.httpMethod),
              !route.path.hasPrefix("/api/v2/plans") else { return }
        span = SentrySDK.span?.startChild(operation: "app.request", description: route.operation)
        span?.setData(value: route.operation, key: "operation")
        span?.setData(value: route.path, key: "http.route")
        span?.setData(value: retry ? 1 : 0, key: "retry_count")
        span?.setData(value: request.timeoutInterval, key: "timeout_seconds")
        span?.setData(value: request.cachePolicy.rawValue, key: "cache_policy")
    }

    func finish(_ outcome: ResultCode, status: Int? = nil) {
        if let status { span?.setData(value: status, key: "http.response.status_code") }
        span?.setTag(value: outcome.rawValue, key: "outcome")
        span?.finish()
    }
}
