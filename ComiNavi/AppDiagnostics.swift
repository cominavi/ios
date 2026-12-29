import Foundation
import Sentry

/// Keeps the route of a URL that a diagnostic records and removes its
/// variable parts.
enum DiagnosticURLs {
    private static let identifier = "{id}"
    private static let queryKeys: Set<String> = [
        "http.query", "http.fragment", "url.query", "url.fragment", "headers", "cookies",
        "body", "response_body", "request_body", "authorization", "user-agent", "plan_id", "token",
    ]
    /// The part after these is always variable, also when it looks like a
    /// word. The second one is also the host of `cominavi://join/…`.
    private static let variableParents: Set<Substring> = ["invitations", "join"]

    /// Keeps the words, versions and Comiket numbers of each URL path. All
    /// other parts of the path, the query and the fragment go away.
    static func redacted(_ text: String) -> String {
        text.replacing(#/([A-Za-z][A-Za-z0-9+.\-]*://)([^/?#\s]*)([^?#\s]*)([?#]\S*)?/#) { match in
            let host = match.output.2.split(separator: "@").last ?? ""
            if host == "cominavi.net" || host == "cominavi.net:443",
               match.output.3.hasPrefix("/api/v2/") {
                let route = URL(string: String(match.output.0)).flatMap { DiagnosticRoute.match($0) }
                let template = route?.path.split(separator: "/").map { part in
                    part.hasPrefix("{") ? identifier : String(part)
                }.joined(separator: "/") ?? "api/v2/unmatched"
                return "https://cominavi.net/" + template
            }
            // Circle.ms routes such as `WebCatalog/GetCircle`. They have
            // their IDs in the query.
            let isCirclems = host == "circle.ms" || host.hasSuffix(".circle.ms")
            var parent = host
            let path = match.output.3.split(separator: "/", omittingEmptySubsequences: false)
                .map { part -> String in
                    guard !part.isEmpty else { return "" }
                    defer { parent = part }
                    let isPlain = !variableParents.contains(parent)
                        && (part.wholeMatch(of: #/v\d+|c?\d{1,4}|[a-z]+(-[a-z]+)*/#) != nil
                            || isCirclems && part.wholeMatch(of: #/[A-Za-z]+/#) != nil)
                    return isPlain ? String(part) : identifier
                }
            return "\(match.output.1)\(host)\(path.joined(separator: "/"))"
        }
    }

    static func redacted(_ data: [String: Any]) -> [String: Any] {
        data.filter { key, _ in
            let key = key.lowercased()
            return !queryKeys.contains(key) && !key.contains(".header.")
                && !key.contains(".body") && !key.hasPrefix("db.query.parameter")
        }.mapValues(redactedValue)
    }

    static func redact(_ breadcrumb: Breadcrumb) -> Breadcrumb {
        breadcrumb.message = breadcrumb.message.map(redacted)
        breadcrumb.data = breadcrumb.data.map(redacted)
        return breadcrumb
    }

    static func redact(_ span: any Span) -> any Span {
        span.spanDescription = span.spanDescription.map(redacted)
        if let code = span.data["status_code"] ?? span.data["http.status_code"] ?? span.data["http.response.status_code"] {
            span.setData(value: code, key: "http.response.status_code")
        }
        let clean = redacted(span.data)
        for key in span.data.keys {
            span.setData(value: clean[key], key: key)
        }
        return span
    }

    static func redact(_ event: Event) -> Event {
        if let request = event.request {
            request.url = request.url.map(redacted)
            request.cookies = nil
            request.headers = nil
            request.queryString = nil
            request.fragment = nil
        }
        event.extra = event.extra.map(redacted)
        event.context = event.context?.mapValues(redacted)
        for exception in event.exceptions ?? [] {
            exception.value = redacted(exception.value)
            if let mechanism = exception.mechanism {
                mechanism.desc = mechanism.desc.map(redacted)
                mechanism.data = mechanism.data.map(redacted)
            }
        }
        return event
    }

    private static func redactedValue(_ value: Any) -> Any {
        switch value {
        case let text as String: redacted(text)
        case let url as URL: redacted(url.absoluteString)
        case let data as [String: Any]: redacted(data)
        case let values as [Any]: values.map(redactedValue)
        default: value
        }
    }
}

enum AppDiagnostics {
    /// The service refused a pending logout for good, and the app dropped it.
    static func pendingLogoutRefused(code: String) {
        SentrySDK.capture(message: "ComiNavi dropped a refused logout: \(code)")
    }

    static func addBreadcrumb(
        _ message: String,
        category: String,
        level: SentryLevel = .info,
        data: [String: Any] = [:]
    ) {
        let breadcrumb = Breadcrumb(level: level, category: category)
        breadcrumb.message = message
        breadcrumb.data = data
        SentrySDK.addBreadcrumb(breadcrumb)
    }

    static func captureFollowingImportFailure(
        _ error: Error? = nil,
        stage: String,
        eventName: String? = nil,
        dataByteCount: Int? = nil
    ) {
        SentrySDK.capture(event: followingImportFailureEvent(
            error,
            stage: stage,
            eventName: eventName,
            dataByteCount: dataByteCount
        ))
    }

    static func followingImportFailureEvent(
        _ error: Error? = nil,
        stage: String,
        eventName: String? = nil,
        dataByteCount: Int? = nil
    ) -> Event {
        let allowed = ["response_metadata", "http_error_decode", "response_content_type", "stream_line_length",
                       "stream_utf8", "stream_incomplete", "progress_decode", "progress_validation",
                       "completion_decode", "error_event_decode"]
        let stage = allowed.contains(stage) ? stage : "unknown"
        let eventName = eventName.map { ["message", "done", "error"].contains($0) ? $0 : "unknown" }
        let diagnostic = followingImportDiagnostic(for: error)
        let description = "The X following import response was invalid at \(stage)."
        let capturedError = NSError(
            domain: "net.cominavi.following-import",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: description,
            ]
        )
        let event = Event(error: capturedError)
        event.message = SentryMessage(formatted: description)
        event.logger = "following_import"
        event.transaction = "FollowingImport.importXFollowings"
        event.tags = [
            "feature": "x_following_import",
            "failure_stage": stage,
            "stream_event": eventName ?? "none",
            "error_kind": diagnostic.kind,
        ]
        event.fingerprint = [
            "x-following-import-invalid-response",
            stage,
            diagnostic.kind,
        ]

        var extra: [String: Any] = [
            "error_type": diagnostic.type,
        ]
        if let eventName {
            extra["stream_event"] = eventName
        }
        if let dataByteCount {
            extra["data_byte_count"] = dataByteCount
        }
        if let codingPath = diagnostic.codingPath {
            extra["coding_path"] = codingPath
        }
        if let debugDescription = diagnostic.debugDescription {
            extra["debug_description"] = debugDescription.isEmpty ? "empty" : diagnostic.kind
        }
        event.extra = extra
        return event
    }

    private static func followingImportDiagnostic(
        for error: Error?
    ) -> (
        kind: String,
        type: String,
        codingPath: String?,
        debugDescription: String?
    ) {
        guard let error else {
            return ("invalid_response", "none", nil, nil)
        }

        let type = String(reflecting: Swift.type(of: error))
        switch error {
        case DecodingError.dataCorrupted(let context):
            return decodingDiagnostic(
                kind: "data_corrupted",
                type: type,
                context: context
            )
        case DecodingError.keyNotFound(let key, let context):
            return decodingDiagnostic(
                kind: "key_not_found",
                type: type,
                context: context,
                terminalKey: key.stringValue
            )
        case DecodingError.typeMismatch(_, let context):
            return decodingDiagnostic(
                kind: "type_mismatch",
                type: type,
                context: context
            )
        case DecodingError.valueNotFound(_, let context):
            return decodingDiagnostic(
                kind: "value_not_found",
                type: type,
                context: context
            )
        default:
            return ("other", type, nil, nil)
        }
    }

    private static func decodingDiagnostic(
        kind: String,
        type: String,
        context: DecodingError.Context,
        terminalKey: String? = nil
    ) -> (
        kind: String,
        type: String,
        codingPath: String?,
        debugDescription: String?
    ) {
        var path = context.codingPath.map(\.stringValue)
        if let terminalKey {
            path.append(terminalKey)
        }
        let keys = ["importedAt", "nextAllowedAt", "source", "followings", "error", "message", "count"]
        path = path.prefix(8).map { keys.contains($0) ? $0 : "*" }
        return (
            kind,
            type,
            path.isEmpty ? "<root>" : path.joined(separator: "."),
            context.debugDescription
        )
    }
}
