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

/// Generated calls, imports and catalog downloads use their task's transaction.
/// URLSession preserves pre-existing sentry-trace and Sentry baggage. Do not
/// change the global scope while concurrent requests are in flight.
enum APIObservation {
    private static func route(_ url: URL, method: String?) -> DiagnosticRoute? {
        guard let route = DiagnosticRoute.match(url, method: method),
              !route.path.hasPrefix("/api/v2/plans") else { return nil }
        return route
    }

    static func filter(_ span: any Span) -> (any Span)? {
        // The SDK can also attach the same request to an unrelated UI
        // transaction. Retain automatic spans for traffic we do not own.
        if Telemetry.shared.active, span.origin == "auto.http.ns_url_session",
           let text = span.data["url"] as? String, let url = URL(string: text),
           let method = span.data["http.request.method"] as? String,
           route(url, method: method) != nil { return nil }
        return DiagnosticURLs.redact(span)
    }

    static func send<Body: Sendable>(
        _ request: URLRequest, retry: Bool = false,
        transport: @Sendable (URLRequest) async throws -> (Body, URLResponse)
    ) async throws -> (Body, URLResponse) {
        let workflow = Workflow.current
        guard workflow != nil || Telemetry.shared.active, let url = request.url,
              let route = route(url, method: request.httpMethod) else { return try await transport(request) }
        let target = "https://cominavi.net" + route.path
        let description = route.method + " " + target
        let child: (any Span)?
        if let workflow {
            child = workflow.requestSpan(description: description)
        } else {
            child = SentrySDK.span?.startChild(operation: "http.client", description: description)
        }
        guard let span = child else { return try await transport(request) }
        defer { span.finish() }
        #if COMINAVI_STAGING
        let channel = "staging"
        #else
        let channel = AppDistribution.current?.rawValue ?? "unknown"
        #endif
        span.setData(value: channel, key: "build_channel")
        span.setData(value: route.operation, key: "operation")
        span.setData(value: route.path, key: "http.route")
        span.setData(value: route.method, key: "http.request.method")
        span.setData(value: target, key: "url")
        span.setData(value: retry ? 1 : 0, key: "retry_count")
        span.setData(value: request.timeoutInterval, key: "timeout_seconds")
        span.setData(value: request.cachePolicy.rawValue, key: "cache_policy")
        let header = span.toTraceHeader().value()
        var traced = request
        traced.setValue(header, forHTTPHeaderField: "sentry-trace")
        traced.setValue("sentry-trace_id=" + header.prefix(32), forHTTPHeaderField: "baggage")
        do {
            let result = try await transport(traced)
            let status = (result.1 as? HTTPURLResponse)?.statusCode
            if let status { span.setData(value: status, key: "http.response.status_code") }
            let outcome: ResultCode = switch status ?? 0 {
            case 200..<400: retry ? .recovered : .success
            case 401: .expired
            case 409: .conflict
            case 400..<500: .rejected
            default: .failed
            }
            span.setTag(value: outcome.rawValue, key: "outcome")
            return result
        } catch {
            span.setTag(value: ResultCode.failure(error).rawValue, key: "outcome")
            throw error
        }
    }
}
