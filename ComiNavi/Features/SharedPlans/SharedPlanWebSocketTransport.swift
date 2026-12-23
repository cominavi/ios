import Foundation
import Network

enum SharedPlanSyncRequestHeader {
    /// The membership generation that the device stored with its replica.
    /// The server binds a new replica only when it is the member's current
    /// generation.
    static let membershipGeneration = "X-ComiNavi-Membership-Generation"
}

protocol SharedPlanSyncRequestAuthorizing: Sendable {
    func sharedPlanSyncWebSocketRequest(planID: String) async throws -> URLRequest
}

protocol SharedPlanSyncSocket: Actor {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    /// Sends a WebSocket ping and returns when its pong arrives. It throws
    /// when the socket fails first. It has no deadline of its own: a socket
    /// that the network dropped without a close gives no answer at all, so
    /// the caller sets the deadline.
    func ping() async throws
    func close() async
}

extension SharedPlanSyncSocket {
    /// A socket with no ping of its own counts as alive.
    func ping() async throws {}
}

protocol SharedPlanSyncConnecting: Sendable {
    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket
}

/// URLSession owns the TLS upgrade and socket lifecycle. The actor keeps its
/// mutable task isolated and enforces a bounded JSON envelope before decoding
/// the separately bounded Automerge payload.
actor URLSessionSharedPlanSyncSocket: SharedPlanSyncSocket {
    static let maximumEnvelopeBytes = 1_500_000

    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        task.maximumMessageSize = Self.maximumEnvelopeBytes
    }

    func send(_ data: Data) async throws {
        guard data.count <= Self.maximumEnvelopeBytes else {
            throw SharedPlanError.syncPayloadTooLarge
        }
        try await task.send(try Self.outboundMessage(for: data))
    }

    /// The Worker wire contract is a UTF-8 JSON text frame. Keeping the
    /// conversion at the URLSession boundary prevents test doubles that carry
    /// `Data` from accidentally masking a binary WebSocket frame in production.
    static func outboundMessage(
        for data: Data
    ) throws -> URLSessionWebSocketTask.Message {
        guard let json = String(data: data, encoding: .utf8) else {
            throw SharedPlanError.syncProtocolViolation
        }
        return .string(json)
    }

    func receive() async throws -> Data {
        let data: Data
        switch try await task.receive() {
        case .data(let value):
            data = value
        case .string(let value):
            data = Data(value.utf8)
        @unknown default:
            throw SharedPlanError.syncProtocolViolation
        }
        guard data.count <= Self.maximumEnvelopeBytes else {
            throw SharedPlanError.syncPayloadTooLarge
        }
        return data
    }

    func ping() async throws {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            task.sendPing { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

final class URLSessionSharedPlanSyncConnector: SharedPlanSyncConnecting,
    @unchecked Sendable
{
    private let delegate: SharedPlanWebSocketSessionDelegate
    private let session: URLSession

    init() {
        let delegate = SharedPlanWebSocketSessionDelegate()
        self.delegate = delegate
        session = URLSession(
            configuration: .default,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        guard let scheme = request.url?.scheme?.lowercased(),
              scheme == "wss" || scheme == "ws"
        else { throw SharedPlanError.syncProtocolViolation }
        let task = session.webSocketTask(with: request)
        let socket = URLSessionSharedPlanSyncSocket(task: task)
        try await delegate.resumeAndWaitUntilOpen(task)
        return socket
    }
}

/// A WebSocket request is not connected merely because `resume()` returned.
/// Keep the Foundation handshake callback as the transport admission boundary
/// so a coordinator never starts its protocol receive loop on a task that has
/// not successfully negotiated HTTP 101 yet.
private final class SharedPlanWebSocketSessionDelegate: NSObject,
    URLSessionWebSocketDelegate, @unchecked Sendable
{
    private let lock = NSLock()
    private var pendingOpen: [Int: CheckedContinuation<Void, Error>] = [:]

    func resumeAndWaitUntilOpen(_ task: URLSessionWebSocketTask) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                precondition(pendingOpen[task.taskIdentifier] == nil)
                pendingOpen[task.taskIdentifier] = continuation
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
            self.complete(
                taskIdentifier: task.taskIdentifier,
                result: .failure(CancellationError())
            )
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        complete(taskIdentifier: webSocketTask.taskIdentifier, result: .success(()))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        complete(taskIdentifier: task.taskIdentifier, result: .failure(error))
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        complete(
            taskIdentifier: webSocketTask.taskIdentifier,
            result: .failure(URLError(.networkConnectionLost))
        )
    }

    private func complete(
        taskIdentifier: Int,
        result: Result<Void, Error>
    ) {
        lock.lock()
        let continuation = pendingOpen.removeValue(forKey: taskIdentifier)
        lock.unlock()
        continuation?.resume(with: result)
    }
}

/// Network.framework provides the same RFC 6455/TLS stack without routing the
/// upgrade through CFNetwork's URL loading layer. This is the production
/// fallback for OS releases where URLSession rejects a valid Cloudflare 101
/// response with `NSURLErrorNetworkConnectionLost` before `didOpen`.
final class NetworkFrameworkSharedPlanSyncConnector: SharedPlanSyncConnecting,
    @unchecked Sendable
{
    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        let socket = try NetworkFrameworkSharedPlanSyncSocket(request: request)
        try await socket.start()
        return socket
    }
}

actor NetworkFrameworkSharedPlanSyncSocket: SharedPlanSyncSocket {
    private static let queue = DispatchQueue(
        label: "llc.mikunet.cominavi.shared-plan-websocket"
    )

    private let connection: NWConnection
    private let openGate: SharedPlanNWConnectionOpenGate

    init(request: URLRequest) throws {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "wss" || scheme == "ws"
        else { throw SharedPlanError.syncProtocolViolation }

        let webSocket = NWProtocolWebSocket.Options(.version13)
        webSocket.autoReplyPing = true
        webSocket.maximumMessageSize = URLSessionSharedPlanSyncSocket.maximumEnvelopeBytes
        let headers = (request.allHTTPHeaderFields ?? [:])
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { (name: $0.key, value: $0.value) }
        webSocket.setAdditionalHeaders(headers)

        let parameters: NWParameters
        if scheme == "wss" {
            parameters = NWParameters(
                tls: NWProtocolTLS.Options(),
                tcp: NWProtocolTCP.Options()
            )
        } else {
            parameters = .tcp
        }
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
        openGate = SharedPlanNWConnectionOpenGate()
    }

    func start() async throws {
        try await openGate.start(connection, queue: Self.queue)
    }

    func send(_ data: Data) async throws {
        guard data.count <= URLSessionSharedPlanSyncSocket.maximumEnvelopeBytes else {
            throw SharedPlanError.syncPayloadTooLarge
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw SharedPlanError.syncProtocolViolation
        }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(
            identifier: "shared-plan-sync",
            metadata: [metadata]
        )
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data,
                contentContext: context,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            )
        }
    }

    func receive() async throws -> Data {
        while true {
            if let data = try await receiveMessage() { return data }
        }
    }

    /// The next message, or nil for a ping or a pong. Network.framework
    /// hands both to the receiver as messages: a pong after the pong
    /// handler ran, a ping after the automatic reply. They carry no sync
    /// frame, so the receive goes on to the next message.
    private func receiveMessage() async throws -> Data? {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Data?, any Error>) in
            connection.receiveMessage { data, context, isComplete, error in
                continuation.resume(with: Result {
                    try Self.syncPayload(
                        data: data,
                        opcode: (context?.protocolMetadata(
                            definition: NWProtocolWebSocket.definition
                        ) as? NWProtocolWebSocket.Metadata)?.opcode,
                        isComplete: isComplete,
                        error: error
                    )
                })
            }
        }
    }

    /// The sync frame of one received message, or nil for a ping or a pong.
    static func syncPayload(
        data: Data?,
        opcode: NWProtocolWebSocket.Opcode?,
        isComplete: Bool,
        error: NWError?
    ) throws -> Data? {
        if let error { throw error }
        guard isComplete, let opcode else { throw SharedPlanError.syncProtocolViolation }
        switch opcode {
        case .ping, .pong:
            return nil
        case .text, .binary:
            guard let data,
                  data.count <= URLSessionSharedPlanSyncSocket.maximumEnvelopeBytes
            else { throw SharedPlanError.syncProtocolViolation }
            return data
        default:
            // A close frame, or a continuation frame outside a message.
            throw SharedPlanError.syncProtocolViolation
        }
    }

    func ping() async throws {
        let outcome = SharedPlanPingOutcome()
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        // The handler gets nil for the pong, and an error when the
        // connection ends first.
        metadata.setPongHandler(Self.queue) { error in
            outcome.finish(error)
        }
        let context = NWConnection.ContentContext(
            identifier: "shared-plan-ping",
            metadata: [metadata]
        )
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            outcome.wait(continuation)
            connection.send(
                content: Data(),
                contentContext: context,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error { outcome.finish(error) }
                }
            )
        }
    }

    func close() {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
        metadata.closeCode = .protocolCode(.goingAway)
        let context = NWConnection.ContentContext(
            identifier: "shared-plan-close",
            metadata: [metadata]
        )
        connection.send(
            content: nil,
            contentContext: context,
            isComplete: true,
            completion: .contentProcessed { [connection] _ in
                connection.cancel()
            }
        )
    }
}

enum SharedPlanNWConnectionOpening {
    /// The result that ends the wait for a connection to open, or nil
    /// while the connection can still open.
    ///
    /// `.waiting` is a failure here. Network.framework enters it after a
    /// refused or timed-out connect, a DNS failure, and a WebSocket upgrade
    /// that the server answered with a status other than 101. It then stays
    /// there until the network path changes, which a congested cell never
    /// does. The coordinator's backoff owns the retry instead.
    static func result(for state: NWConnection.State) -> Result<Void, Error>? {
        switch state {
        case .ready:
            return .success(())
        case .waiting(let error), .failed(let error):
            return .failure(error)
        case .cancelled:
            return .failure(CancellationError())
        default:
            return nil
        }
    }
}

/// The first result of one ping: its pong, or the error that ended it. The
/// pong handler and the send completion can both report, in either order.
private final class SharedPlanPingOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?
    private var result: Result<Void, any Error>?

    func wait(_ continuation: CheckedContinuation<Void, any Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func finish(_ error: (any Error)?) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        let result: Result<Void, any Error> = error.map { .failure($0) } ?? .success(())
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}

private final class SharedPlanNWConnectionOpenGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    func start(_ connection: NWConnection, queue: DispatchQueue) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                precondition(self.continuation == nil)
                self.continuation = continuation
                lock.unlock()
                connection.stateUpdateHandler = { [weak self, weak connection] state in
                    guard let result = SharedPlanNWConnectionOpening.result(for: state),
                          self?.complete(result) == true
                    else { return }
                    // A connection that waits can still open later, with
                    // nobody to use it. An open one holds one of the
                    // member's sessions on the server.
                    if case .waiting = state { connection?.cancel() }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
            self.complete(.failure(CancellationError()))
        }
    }

    /// Returns whether this result ended the wait.
    @discardableResult
    private func complete(_ result: Result<Void, Error>) -> Bool {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        return continuation != nil
    }
}

enum SharedPlanSyncConnectionStatus: Equatable, Sendable {
    case idle
    case connecting
    case connected(mutationsEnabled: Bool, pendingOperationCount: Int)
    case synchronized(mutationsEnabled: Bool, pendingOperationCount: Int)
    case reconnecting(String)
    case quarantined(SharedPlanSyncIssue)

    var permitsContentMutations: Bool {
        switch self {
        case .connected(true, _), .synchronized(true, _): true
        default: false
        }
    }
}

struct SharedPlanSyncCoordinatorCallbacks: Sendable {
    let pendingOperationCount: @Sendable () async -> Int
    let generateOutboundFrame: @Sendable (
        SharedPlanSyncSession
    ) async throws -> SharedPlanClientSyncFrame?
    let receiveServerFrame: @Sendable (
        SharedPlanSyncSession,
        SharedPlanServerSyncFrame
    ) async throws -> Bool
    let receiveAcknowledgement: @Sendable (
        SharedPlanSyncSession,
        SharedPlanSyncAcknowledgement
    ) async throws -> Set<UUID>
    let receiveError: @Sendable (SharedPlanSyncErrorFrame) async -> SharedPlanSyncIssue?
    let updateStatus: @Sendable (SharedPlanSyncConnectionStatus) async -> Void
    var reportFailure: (@Sendable (SharedPlanSyncFailure) async -> Void)? = nil
}

private enum SharedPlanInboundSyncMessage {
    case hello(SharedPlanSyncHello)
    case sync(SharedPlanServerSyncFrame)
    case acknowledgement(SharedPlanSyncAcknowledgement)
    case error(SharedPlanSyncErrorFrame)

    private struct Header: Decodable {
        let v: Int
        let type: String
    }

    static func decode(_ data: Data) throws -> SharedPlanInboundSyncMessage {
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.v == 1 else { throw SharedPlanError.syncProtocolViolation }
        switch header.type {
        case "hello":
            return .hello(try decoder.decode(SharedPlanSyncHello.self, from: data))
        case "sync":
            return .sync(try decoder.decode(SharedPlanServerSyncFrame.self, from: data))
        case "ack":
            return .acknowledgement(
                try decoder.decode(SharedPlanSyncAcknowledgement.self, from: data)
            )
        case "error":
            return .error(try decoder.decode(SharedPlanSyncErrorFrame.self, from: data))
        default:
            throw SharedPlanError.syncProtocolViolation
        }
    }
}

private enum SharedPlanSyncLoopError: Error {
    case timeout
    case terminal
}

/// The first of an operation's result, its deadline, and a cancellation.
/// The caller waits for the first one only, so an operation that never
/// ends cannot hold it.
private actor SharedPlanFirstOutcome<Value: Sendable> {
    private var outcome: Result<Value, any Error>?
    private var waiter: CheckedContinuation<Value, any Error>?

    /// Returns false when another outcome already won.
    func finish(_ outcome: Result<Value, any Error>) -> Bool {
        guard self.outcome == nil else { return false }
        self.outcome = outcome
        waiter?.resume(with: outcome)
        waiter = nil
        return true
    }

    func value() async throws -> Value {
        if let outcome { return try outcome.get() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
}

/// Suspends for a duration. A test passes a clock that it moves by hand.
typealias SharedPlanSyncSleep = @Sendable (_ nanoseconds: UInt64) async throws -> Void

private actor SharedPlanReceiveRaceGate {
    private var hasWinner = false

    func claim() -> Bool {
        guard !hasWinner else { return false }
        hasWinner = true
        return true
    }
}

/// What ended an idle wait on a quiet socket.
private enum SharedPlanIdleEvent: @unchecked Sendable {
    case data(Data)
    case failure(any Error)
    /// Local changes were committed and should be sent.
    case localChanges
    /// The socket was quiet for the idle interval, or the app came back to
    /// the foreground: ask the server for a sign of life.
    case pingDue
}

private enum SharedPlanReceiveRaceOutcome: @unchecked Sendable {
    case data(Data)
    case failure(any Error)
    case timeout
    case ignored
}

/// One open plan owns one coordinator. Raw frames, SyncState, direction
/// sequences, and receipt hashes never leave its live ordered session. A
/// reconnect discards all of them, reloads fresh auth, and regenerates from the
/// durable Automerge document plus semantic-operation ledger.
actor SharedPlanSyncCoordinator {
    private let planID: String
    private let authorizer: any SharedPlanSyncRequestAuthorizing
    private let connector: any SharedPlanSyncConnecting
    private let session: SharedPlanSyncSession
    private let callbacks: SharedPlanSyncCoordinatorCallbacks
    private let receiveTimeoutNanoseconds: UInt64
    private let maximumExactFrameRetries: Int
    private let reconnectBaseDelayNanoseconds: UInt64
    private let connectTimeoutNanoseconds: UInt64
    /// How long a session must go on after the server's first answer before
    /// it counts as healthy.
    private let healthySessionNanoseconds: UInt64
    private let idlePingIntervalNanoseconds: UInt64
    private let pongTimeoutNanoseconds: UInt64
    private let sleep: SharedPlanSyncSleep
    private let reconnectJitter: @Sendable () -> Double

    private var runTask: Task<Void, Never>?
    private var socket: (any SharedPlanSyncSocket)?
    private var generation: UInt64 = 0
    /// The one receive in flight on the live socket. A wake for local
    /// changes ends an idle wait without abandoning it, so no frame is lost
    /// and no second receive is started.
    private var inFlightReceive: Task<Data, any Error>?
    private var idleWaiter: CheckedContinuation<SharedPlanIdleEvent, Never>?
    private var idleWaitToken: UInt64 = 0
    private var hasLocalChanges = false
    private var stage: SharedPlanSyncFailure.Stage = .authorize
    private var exactRetryCount = 0
    /// Counts the sessions, so a late health timer cannot vouch for a later
    /// session.
    private var sessionToken: UInt64 = 0
    /// The last session that went on for the health interval.
    private var healthIntervalToken: UInt64?
    /// The last session that proved healthy.
    private var healthySessionToken: UInt64?
    /// The run that waits out a reconnect delay, if one does.
    private var reconnectWaitGeneration: UInt64?
    /// Pings of this coordinator that got no pong in time.
    private var pongTimeoutCount = 0

    init(
        planID: String,
        authorizer: any SharedPlanSyncRequestAuthorizing,
        connector: any SharedPlanSyncConnecting,
        session: SharedPlanSyncSession,
        callbacks: SharedPlanSyncCoordinatorCallbacks,
        receiveTimeoutNanoseconds: UInt64 = 30_000_000_000,
        maximumExactFrameRetries: Int = 2,
        reconnectBaseDelayNanoseconds: UInt64 = 1_000_000_000,
        connectTimeoutNanoseconds: UInt64 = 20_000_000_000,
        healthySessionNanoseconds: UInt64 = 30_000_000_000,
        idlePingIntervalNanoseconds: UInt64 = 25_000_000_000,
        pongTimeoutNanoseconds: UInt64 = 10_000_000_000,
        sleep: @escaping SharedPlanSyncSleep = { try await Task.sleep(nanoseconds: $0) },
        reconnectJitter: @escaping @Sendable () -> Double = {
            Double.random(in: SharedPlanSyncCoordinator.reconnectJitterRange)
        }
    ) {
        self.planID = planID
        self.authorizer = authorizer
        self.connector = connector
        self.session = session
        self.callbacks = callbacks
        self.receiveTimeoutNanoseconds = receiveTimeoutNanoseconds
        self.maximumExactFrameRetries = maximumExactFrameRetries
        self.reconnectBaseDelayNanoseconds = reconnectBaseDelayNanoseconds
        self.connectTimeoutNanoseconds = connectTimeoutNanoseconds
        self.healthySessionNanoseconds = healthySessionNanoseconds
        self.idlePingIntervalNanoseconds = idlePingIntervalNanoseconds
        self.pongTimeoutNanoseconds = pongTimeoutNanoseconds
        self.sleep = sleep
        self.reconnectJitter = reconnectJitter
    }

    /// Each reconnect delay is multiplied by a random factor in this range,
    /// so the phones of one hall do not all come back in the same second
    /// after the cell drops them together.
    static let reconnectJitterRange = 0.5...1.5
    static let maximumReconnectDelayNanoseconds: UInt64 = 30_000_000_000

    /// The delay before reconnect attempt `attempt + 1`: the base delay
    /// doubled for each failed attempt, at most 30 s, times the jitter.
    static func reconnectDelayNanoseconds(
        base: UInt64,
        attempt: Int,
        jitter: Double
    ) -> UInt64 {
        let multiplier = UInt64(1) << UInt64(min(max(attempt, 0), 5))
        let (scaled, overflow) = base.multipliedReportingOverflow(by: multiplier)
        let capped = overflow
            ? maximumReconnectDelayNanoseconds
            : min(maximumReconnectDelayNanoseconds, scaled)
        let factor = min(max(jitter, reconnectJitterRange.lowerBound), reconnectJitterRange.upperBound)
        return UInt64(Double(capped) * factor)
    }

    func start() {
        guard runTask == nil else { return }
        launchRunTask()
    }

    /// Whether a run exists. A coordinator that was stopped, or whose run
    /// ended for good, has none.
    var hasRun: Bool { runTask != nil }

    /// Whether the newest session proved healthy.
    var isSessionHealthy: Bool { healthySessionToken == sessionToken }

    func documentIdentity() async -> SharedPlanSyncDocumentIdentity {
        await session.documentIdentity()
    }

    private func launchRunTask() {
        generation &+= 1
        let currentGeneration = generation
        runTask = Task { [weak self] in
            await self?.run(generation: currentGeneration)
            await self?.finishedRun(generation: currentGeneration)
        }
    }

    func restartAfterNetworkRecovery() async {
        generation &+= 1
        let restartGeneration = generation
        runTask?.cancel()
        runTask = nil
        await stopSocketOnly()
        // A stop, a start or another restart can come during the close.
        // It decides what runs next: a run started here would bring a
        // stopped coordinator back, or run beside the other one.
        guard generation == restartGeneration else { return }
        launchRunTask()
    }

    /// The app is in the foreground again.
    ///
    /// After a long absence the socket is most likely gone, with no close
    /// from the network to say so, and the member is looking at the plan
    /// now: start a new session at once. The same holds while the
    /// coordinator waits out a reconnect delay. After a short absence the
    /// socket is most likely alive, and a new session costs a connect on a
    /// network that may be slow: a quiet socket is asked for a sign of life
    /// now, not at the end of its idle interval. A session that connects or
    /// waits for an answer keeps its own deadline.
    ///
    /// A coordinator that was stopped, or whose run ended for good, stays
    /// as it is.
    func appBecameActive(afterLongAbsence: Bool) async {
        guard hasRun else { return }
        if afterLongAbsence || isWaitingToReconnect {
            await restartAfterNetworkRecovery()
        } else if let idleWaiter {
            self.idleWaiter = nil
            idleWaiter.resume(returning: .pingDue)
        }
    }

    /// Whether the last session failed and the next connect has not begun.
    private var isWaitingToReconnect: Bool {
        hasRun && reconnectWaitGeneration == generation
    }

    /// Connects now if the coordinator waits out a reconnect delay. The app
    /// has only seconds before iOS suspends it, and a delay can be longer.
    func endReconnectDelay() async {
        guard isWaitingToReconnect else { return }
        await restartAfterNetworkRecovery()
    }

    /// Local changes are durable when this is called. The live session
    /// sends them as its next incremental frame: a quiet socket's idle wait
    /// ends at once, and a session waiting for a response sends them after
    /// it (design §9.2). Without a live session they go out on connect.
    func localChangesAvailable() {
        if let idleWaiter {
            self.idleWaiter = nil
            idleWaiter.resume(returning: .localChanges)
        } else {
            hasLocalChanges = true
        }
    }

    func stop() async {
        generation &+= 1
        runTask?.cancel()
        runTask = nil
        await stopSocketOnly()
        await callbacks.updateStatus(.idle)
    }

    private func run(generation expectedGeneration: UInt64) async {
        var retryAttempt = 0
        while isCurrent(expectedGeneration) {
            sessionToken &+= 1
            let token = sessionToken
            do {
                exactRetryCount = 0
                stage = .authorize
                await callbacks.updateStatus(.connecting)
                var request = try await authorizer.sharedPlanSyncWebSocketRequest(planID: planID)
                // A legacy replica presents no generation.
                request.setValue(
                    session.membershipGeneration.map { String($0) },
                    forHTTPHeaderField: SharedPlanSyncRequestHeader.membershipGeneration
                )
                guard isCurrent(expectedGeneration) else { return }
                stage = .connect
                let connectedSocket = try await connectBeforeDeadline(request)
                guard isCurrent(expectedGeneration) else {
                    await connectedSocket.close()
                    return
                }
                socket = connectedSocket
                try await runLiveSession(
                    socket: connectedSocket,
                    generation: expectedGeneration,
                    token: token
                )
                throw SharedPlanSyncLoopError.timeout
            } catch is CancellationError {
                break
            } catch SharedPlanSyncLoopError.terminal {
                break
            } catch {
                guard isCurrent(expectedGeneration) else { break }
                // From here on a return to the foreground starts a new
                // session, also before the delay below begins.
                reconnectWaitGeneration = expectedGeneration
                if stage != .server, !SharedPlanErrorHandling.isCancellation(error) {
                    let cause: Error = error is SharedPlanSyncLoopError ? URLError(.timedOut) : error
                    await report(SharedPlanSyncFailure(stage: stage, error: cause, retryable: true))
                    guard isCurrent(expectedGeneration) else { break }
                }
                await stopSocketOnly()
                guard isCurrent(expectedGeneration) else { break }
                await callbacks.updateStatus(.reconnecting(error.localizedDescription))
                guard isCurrent(expectedGeneration) else { break }
                // Only a healthy session starts the backoff again: one that
                // went on for the health interval or got a pong. An answer
                // alone does not count: a server that answers one frame and
                // then drops every socket would get each phone back every
                // second, for as long as it is overloaded.
                if healthySessionToken == token { retryAttempt = 0 }
                let delay = Self.reconnectDelayNanoseconds(
                    base: reconnectBaseDelayNanoseconds,
                    attempt: retryAttempt,
                    jitter: reconnectJitter()
                )
                retryAttempt += 1
                do {
                    try await sleep(delay)
                } catch {
                    break
                }
                if reconnectWaitGeneration == expectedGeneration {
                    reconnectWaitGeneration = nil
                }
            }
        }
        if isCurrent(expectedGeneration) {
            await stopSocketOnly()
        }
    }

    /// Connects, or fails with a timeout at the deadline. Network.framework
    /// has no connect timeout of its own: a TCP or TLS handshake, or an
    /// upgrade request, that gets no answer stays in `.preparing`.
    ///
    /// The wait ends at the deadline even when the connector does not react
    /// to its cancellation. A socket that still opens after that is closed
    /// here, because nothing else will ever hold it.
    private func connectBeforeDeadline(
        _ request: URLRequest
    ) async throws -> any SharedPlanSyncSocket {
        let race = SharedPlanFirstOutcome<any SharedPlanSyncSocket>()
        let attempt = Task { [connector] in
            do {
                let socket = try await connector.connect(request: request)
                if await !race.finish(.success(socket)) { await socket.close() }
            } catch {
                _ = await race.finish(.failure(error))
            }
        }
        let deadline = Task { [sleep, connectTimeoutNanoseconds] in
            do {
                try await sleep(connectTimeoutNanoseconds)
            } catch {
                return
            }
            if await race.finish(.failure(URLError(.timedOut))) { attempt.cancel() }
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try await race.value()
        } onCancel: {
            attempt.cancel()
            Task { _ = await race.finish(.failure(CancellationError())) }
        }
    }

    private func report(_ failure: SharedPlanSyncFailure) async {
        guard let reportFailure = callbacks.reportFailure else { return }
        var enriched = failure
        enriched.counters.merge(await session.diagnosticCounters()) { current, _ in current }
        enriched.counters["exact_retries"] = exactRetryCount
        enriched.counters["exact_retry_limit"] = maximumExactFrameRetries
        enriched.counters["pong_timeouts"] = pongTimeoutCount
        await reportFailure(enriched)
    }

    /// Ends the health interval of the session after
    /// `healthySessionNanoseconds`, if nothing cancels the timer first.
    private func startHealthTimer(token: UInt64) -> Task<Void, Never> {
        Task { [weak self, sleep, healthySessionNanoseconds] in
            do {
                try await sleep(healthySessionNanoseconds)
            } catch {
                return
            }
            await self?.healthIntervalPassed(token: token)
        }
    }

    /// The session went on for the health interval. It is healthy, unless a
    /// frame still waits for its answer: a server that hangs after its first
    /// answer is silent for the whole interval. The next answer decides then.
    private func healthIntervalPassed(token: UInt64) async {
        guard !Task.isCancelled, token == sessionToken else { return }
        healthIntervalToken = token
        guard await session.outboundFrameAwaitingResponse() == nil else { return }
        // The session can end during that lookup.
        guard !Task.isCancelled else { return }
        markSessionHealthy(token: token)
    }

    private func markSessionHealthy(token: UInt64) {
        guard token == sessionToken else { return }
        healthySessionToken = token
    }

    private func runLiveSession(
        socket: any SharedPlanSyncSocket,
        generation expectedGeneration: UInt64,
        token: UInt64
    ) async throws {
        // Starts at the server's first answer to a frame of this session.
        var healthTimer: Task<Void, Never>?
        defer { healthTimer?.cancel() }
        func recordAnswer() {
            if healthTimer == nil { healthTimer = startHealthTimer(token: token) }
            if healthIntervalToken == token { markSessionHealthy(token: token) }
        }
        stage = .hello
        let firstData = try await receiveWithTimeout(from: socket)
        guard case .hello(let hello) = try SharedPlanInboundSyncMessage.decode(firstData)
        else { throw SharedPlanError.syncProtocolViolation }
        try ensureCurrent(expectedGeneration)
        try await session.receiveHello(hello)
        try ensureCurrent(expectedGeneration)
        // The server's decision for this session. A restart resets the
        // shared session, so this run never reads the flag from it: a reset
        // value would look like a server that turned mutations off.
        let mutationsEnabled = hello.mutationsEnabled
        if let replicaGeneration = session.membershipGeneration,
           let currentGeneration = hello.membershipGeneration,
           replicaGeneration != currentGeneration
        {
            // The replica got its authority in an older membership generation:
            // the member was removed (and maybe reinstated) since. The server
            // must not receive any frame from it, so end the session before
            // the first frame and let the store replace the replica, as if
            // the server had rejected it.
            let mismatch = SharedPlanSyncErrorFrame(
                v: 1,
                type: "error",
                code: SharedPlanSyncErrorFrame.unregisteredPlanActorCode,
                message: "The replica belongs to an earlier membership generation.",
                retryable: false,
                details: nil
            )
            var failure = SharedPlanSyncFailure(server: mismatch)
            failure.stage = .hello
            await report(failure)
            guard isCurrent(expectedGeneration) else { throw CancellationError() }
            await session.disconnect()
            let issue = await callbacks.receiveError(mismatch)
            if let issue { await callbacks.updateStatus(.quarantined(issue)) }
            throw SharedPlanSyncLoopError.terminal
        }
        var hasSentNegotiation = false
        try await publishConnectedStatus(
            synchronized: false,
            mutationsEnabled: mutationsEnabled,
            generation: expectedGeneration
        )
        hasSentNegotiation = try await sendNextFrameIfAvailable(
            to: socket,
            hasSentNegotiation: hasSentNegotiation,
            mutationsEnabled: mutationsEnabled,
            generation: expectedGeneration
        ) || hasSentNegotiation

        while isCurrent(expectedGeneration) {
            stage = .receive
            let data: Data
            do {
                let awaitsResponse = await session.outboundFrameAwaitingResponse() != nil
                // A restart can come during that lookup. A replaced run
                // must not start a receive: the coordinator keeps one
                // receive in flight, and the new run would take this one,
                // on the closed socket, for its own.
                try ensureCurrent(expectedGeneration)
                if awaitsResponse {
                    data = try await receiveWithTimeout(from: socket)
                } else {
                    // A quiet synchronized socket is healthy only while the
                    // server still answers on it. A cell that drops a
                    // connection sends no close, so after the idle interval
                    // the run pings and expects the pong. Response deadlines
                    // apply while an outbound frame awaits its answer.
                    switch await waitWhileIdle(on: socket) {
                    case .data(let received):
                        data = received
                    case .failure(let error):
                        throw error
                    case .localChanges:
                        hasSentNegotiation = try await sendNextFrameIfAvailable(
                            to: socket,
                            hasSentNegotiation: hasSentNegotiation,
                            mutationsEnabled: mutationsEnabled,
                            generation: expectedGeneration
                        ) || hasSentNegotiation
                        continue
                    case .pingDue:
                        // Only the pong can prove a quiet socket healthy.
                        // The timer must not end during the wait for it.
                        healthTimer?.cancel()
                        try await confirmSocketAnswers(socket)
                        try ensureCurrent(expectedGeneration)
                        markSessionHealthy(token: token)
                        continue
                    }
                }
            } catch SharedPlanSyncLoopError.timeout {
                guard let exactFrame = await session.outboundFrameAwaitingResponse(),
                      exactRetryCount < maximumExactFrameRetries
                else { throw SharedPlanSyncLoopError.timeout }
                try ensureCurrent(expectedGeneration)
                stage = .send
                try await socket.send(JSONEncoder().encode(exactFrame))
                exactRetryCount += 1
                continue
            }

            // A restart or a stop can come while this run waits. The frame
            // belongs to a session that the restart ended, so it is not
            // applied.
            try ensureCurrent(expectedGeneration)
            stage = .decode
            switch try SharedPlanInboundSyncMessage.decode(data) {
            case .hello:
                throw SharedPlanError.syncProtocolViolation

            case .sync(let frame):
                stage = .merge
                _ = try await callbacks.receiveServerFrame(session, frame)
                recordAnswer()
                try await publishConnectedStatus(
                    synchronized: true,
                    mutationsEnabled: mutationsEnabled,
                    generation: expectedGeneration
                )

            case .acknowledgement(let acknowledgement):
                stage = .acknowledge
                _ = try await callbacks.receiveAcknowledgement(session, acknowledgement)
                recordAnswer()
                try await publishConnectedStatus(
                    synchronized: true,
                    mutationsEnabled: mutationsEnabled,
                    generation: expectedGeneration
                )

            case .error(let error):
                stage = .server
                await report(SharedPlanSyncFailure(server: error))
                guard isCurrent(expectedGeneration) else { throw CancellationError() }
                await session.receiveError(error)
                let issue = await callbacks.receiveError(error)
                if let issue { await callbacks.updateStatus(.quarantined(issue)) }
                if !error.retryable || issue != nil {
                    throw SharedPlanSyncLoopError.terminal
                }
                throw SharedPlanSyncLoopError.timeout
            }

            exactRetryCount = 0
            hasSentNegotiation = try await sendNextFrameIfAvailable(
                to: socket,
                hasSentNegotiation: hasSentNegotiation,
                mutationsEnabled: mutationsEnabled,
                generation: expectedGeneration
            ) || hasSentNegotiation
        }
    }

    /// Every `await` here can let a restart or a stop in. The run is checked
    /// after each one, so a run that is no longer current sends nothing and
    /// publishes nothing.
    @discardableResult
    private func sendNextFrameIfAvailable(
        to socket: any SharedPlanSyncSocket,
        hasSentNegotiation: Bool,
        mutationsEnabled serverAllowsMutations: Bool,
        generation expectedGeneration: UInt64
    ) async throws -> Bool {
        try ensureCurrent(expectedGeneration)
        stage = .send
        let pendingCount = await callbacks.pendingOperationCount()
        try ensureCurrent(expectedGeneration)
        // A fresh Automerge state first advertises heads. That read-only
        // negotiation is safe, but once the server asks for local changes the
        // held mutation flag must prevent uploading them.
        guard serverAllowsMutations || pendingCount == 0 || !hasSentNegotiation else {
            await callbacks.updateStatus(.connected(
                mutationsEnabled: false,
                pendingOperationCount: pendingCount
            ))
            return false
        }
        guard let frame = try await callbacks.generateOutboundFrame(session) else {
            return false
        }
        try ensureCurrent(expectedGeneration)
        try await socket.send(JSONEncoder().encode(frame))
        return true
    }

    /// Publishes the hello's `mutationsEnabled`, never the shared session's
    /// current value: the store saves a published `false` as the loss of
    /// the offline edit authority.
    private func publishConnectedStatus(
        synchronized: Bool,
        mutationsEnabled enabled: Bool,
        generation expectedGeneration: UInt64
    ) async throws {
        try ensureCurrent(expectedGeneration)
        let status: SharedPlanSyncConnectionStatus
        let pendingCount = await callbacks.pendingOperationCount()
        try ensureCurrent(expectedGeneration)
        if synchronized {
            status = .synchronized(
                mutationsEnabled: enabled,
                pendingOperationCount: pendingCount
            )
        } else {
            status = .connected(
                mutationsEnabled: enabled,
                pendingOperationCount: pendingCount
            )
        }
        await callbacks.updateStatus(status)
    }

    /// The receive in flight on `socket`, started if none is.
    private func pendingReceive(
        on socket: any SharedPlanSyncSocket
    ) -> Task<Data, any Error> {
        if let inFlightReceive { return inFlightReceive }
        let receive = Task { try await socket.receive() }
        inFlightReceive = receive
        return receive
    }

    /// Waits for the next frame or for local changes, whichever comes
    /// first. A frame that arrives after a wake stays in the in-flight
    /// receive for the next wait.
    private func waitWhileIdle(
        on socket: any SharedPlanSyncSocket
    ) async -> SharedPlanIdleEvent {
        if hasLocalChanges {
            hasLocalChanges = false
            return .localChanges
        }
        let receive = pendingReceive(on: socket)
        idleWaitToken &+= 1
        let token = idleWaitToken
        let idleTimer = Task { [weak self, sleep, idlePingIntervalNanoseconds] in
            do {
                try await sleep(idlePingIntervalNanoseconds)
            } catch {
                return
            }
            await self?.finishIdleWait(token: token, with: .pingDue)
        }
        defer { idleTimer.cancel() }
        let event = await withCheckedContinuation { continuation in
            idleWaiter = continuation
            Task { [weak self] in
                let event: SharedPlanIdleEvent
                switch await receive.result {
                case .success(let data): event = .data(data)
                case .failure(let error): event = .failure(error)
                }
                await self?.finishIdleWait(token: token, with: event)
            }
        }
        switch event {
        case .localChanges, .pingDue:
            // The receive stays in flight for the next wait.
            return event
        case .data, .failure:
            finishReceive(receive)
            return event
        }
    }

    /// Pings the server and waits for the pong, at most for the pong
    /// deadline. The receive in flight stays in flight, so a frame that
    /// arrives during the wait is not lost.
    private func confirmSocketAnswers(_ socket: any SharedPlanSyncSocket) async throws {
        let race = SharedPlanFirstOutcome<Void>()
        let ping = Task {
            do {
                try await socket.ping()
                _ = await race.finish(.success(()))
            } catch {
                _ = await race.finish(.failure(error))
            }
        }
        let deadline = Task { [sleep, pongTimeoutNanoseconds] in
            do {
                try await sleep(pongTimeoutNanoseconds)
            } catch {
                return
            }
            _ = await race.finish(.failure(SharedPlanSyncLoopError.timeout))
        }
        defer {
            ping.cancel()
            deadline.cancel()
        }
        do {
            try await withTaskCancellationHandler {
                try await race.value()
            } onCancel: {
                Task { _ = await race.finish(.failure(CancellationError())) }
            }
        } catch SharedPlanSyncLoopError.timeout {
            pongTimeoutCount += 1
            throw SharedPlanSyncLoopError.timeout
        }
    }

    /// Forgets `receive` once it has ended. A run that a restart replaced
    /// can end its receive late, after the new run started one on the new
    /// socket, so only the same receive is cleared.
    private func finishReceive(_ receive: Task<Data, any Error>) {
        if inFlightReceive == receive { inFlightReceive = nil }
    }

    private func finishIdleWait(token: UInt64, with event: SharedPlanIdleEvent) {
        guard token == idleWaitToken, let idleWaiter else { return }
        self.idleWaiter = nil
        idleWaiter.resume(returning: event)
    }

    private func receiveWithTimeout(
        from socket: any SharedPlanSyncSocket
    ) async throws -> Data {
        let timeout = receiveTimeoutNanoseconds
        let sleep = self.sleep
        let gate = SharedPlanReceiveRaceGate()
        let receive = pendingReceive(on: socket)
        defer { finishReceive(receive) }
        return try await withThrowingTaskGroup(
            of: SharedPlanReceiveRaceOutcome.self
        ) { group in
            group.addTask {
                do {
                    let data = try await receive.value
                    return await gate.claim() ? .data(data) : .ignored
                } catch {
                    return await gate.claim() ? .failure(error) : .ignored
                }
            }
            group.addTask {
                do {
                    try await sleep(timeout)
                } catch {
                    return .ignored
                }
                guard await gate.claim() else { return .ignored }
                // Some URLSessionWebSocketTask receives do not complete merely
                // because their Swift task was cancelled. Close this exact
                // live socket at the deadline so the receive child unblocks
                // before structured concurrency waits for group teardown.
                await socket.close()
                return .timeout
            }
            while let outcome = try await group.next() {
                switch outcome {
                case .data(let data):
                    group.cancelAll()
                    return data
                case .failure(let error):
                    group.cancelAll()
                    throw error
                case .timeout:
                    group.cancelAll()
                    throw SharedPlanSyncLoopError.timeout
                case .ignored:
                    continue
                }
            }
            throw SharedPlanSyncLoopError.timeout
        }
    }

    private func isCurrent(_ expectedGeneration: UInt64) -> Bool {
        generation == expectedGeneration && !Task.isCancelled
    }

    /// Ends a run that a restart or a stop replaced.
    private func ensureCurrent(_ expectedGeneration: UInt64) throws {
        guard isCurrent(expectedGeneration) else { throw CancellationError() }
    }

    private func finishedRun(generation finishedGeneration: UInt64) {
        guard generation == finishedGeneration else { return }
        runTask = nil
    }

    private func stopSocketOnly() async {
        // Detach the socket before the first `await`. A run that starts
        // during the close must not lose its own socket or receive to the
        // end of this call.
        let closingSocket = socket
        let closingGeneration = generation
        socket = nil
        inFlightReceive = nil
        if let idleWaiter {
            self.idleWaiter = nil
            idleWaiter.resume(returning: .failure(CancellationError()))
        }
        if let closingSocket { await closingSocket.close() }
        // A restart or a start can come during the close. It ends the
        // session by itself, and its new run may already have a hello:
        // a disconnect now would reset that new session.
        guard generation == closingGeneration else { return }
        await session.disconnect()
    }
}
