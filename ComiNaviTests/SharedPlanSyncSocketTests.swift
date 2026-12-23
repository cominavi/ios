import Foundation
import Network
import XCTest
@testable import ComiNavi

/// The production Network.framework socket against a real server on the
/// loopback interface. These tests show what `NWConnection` does, which the
/// scripted socket of the coordinator tests cannot.
final class SharedPlanSyncSocketTests: XCTestCase {
    func testConnectorOpensSendsAndReceivesTextFrames() async throws {
        let server = try LoopbackSyncServer(.webSocket(echo: true))
        let port = try await server.start()
        defer { server.stop() }

        let socket = try await NetworkFrameworkSharedPlanSyncConnector()
            .connect(request: Self.request(port: port))
        let envelope = Data(#"{"v":1,"type":"sync"}"#.utf8)
        try await socket.send(envelope)
        let echoed = try await socket.receive()
        XCTAssertEqual(echoed, envelope)
        await socket.close()
    }

    /// The server answers the upgrade with a status other than 101, as it
    /// does for a full session table (409), a revoked member (403), an
    /// expired token (401) and an overloaded edge (503). `NWConnection`
    /// reports that as `.waiting` and never as `.failed`, so the connect
    /// must end there instead of waiting for a path change.
    func testConnectorFailsWhenTheServerRejectsTheUpgrade() async throws {
        let server = try LoopbackSyncServer(.rejectUpgrade(status: 503))
        let port = try await server.start()
        defer { server.stop() }

        do {
            let socket = try await NetworkFrameworkSharedPlanSyncConnector()
                .connect(request: Self.request(port: port))
            await socket.close()
            XCTFail("A rejected upgrade must not open a socket")
        } catch {
            XCTAssertFalse(error is CancellationError, "Nothing cancelled this connect")
        }
    }

    func testConnectorFailsWhenTheConnectionIsRefused() async throws {
        // A port that had a listener a moment ago, and has none now.
        let server = try LoopbackSyncServer(.webSocket(echo: false))
        let port = try await server.start()
        await server.stopAndWait()

        do {
            let socket = try await NetworkFrameworkSharedPlanSyncConnector()
                .connect(request: Self.request(port: port))
            await socket.close()
            XCTFail("A refused connection must not open a socket")
        } catch {
            XCTAssertFalse(error is CancellationError, "Nothing cancelled this connect")
        }
    }

    // MARK: Ping and pong

    /// Network.framework also hands the pong to the receiver, as a message
    /// with no data. It is not a sync frame, and the frame after it must
    /// arrive. The receive is open during the pings, as in the coordinator:
    /// without one, the second pong waits behind the first.
    func testPingReturnsWithThePongAndTheNextFrameStillArrives() async throws {
        let server = try LoopbackSyncServer(.webSocket(echo: true))
        let port = try await server.start()
        defer { server.stop() }

        let socket = try await NetworkFrameworkSharedPlanSyncConnector()
            .connect(request: Self.request(port: port))
        let received = Task { try await socket.receive() }
        try await socket.ping()
        try await socket.ping()
        let envelope = Data(#"{"v":1,"type":"sync"}"#.utf8)
        try await socket.send(envelope)
        let echoed = try await received.value
        XCTAssertEqual(echoed, envelope)
        await socket.close()
    }

    /// A ping from the server is answered by Network.framework and is then
    /// handed to the receiver too.
    func testAPingFromTheServerIsNotASyncFrame() async throws {
        let server = try LoopbackSyncServer(.webSocket(echo: true, pingsBeforeEcho: true))
        let port = try await server.start()
        defer { server.stop() }

        let socket = try await NetworkFrameworkSharedPlanSyncConnector()
            .connect(request: Self.request(port: port))
        let envelope = Data(#"{"v":1,"type":"sync"}"#.utf8)
        try await socket.send(envelope)
        let echoed = try await socket.receive()
        XCTAssertEqual(echoed, envelope)
        await socket.close()
    }

    /// With no pong the ping has no end of its own: the coordinator sets
    /// the deadline and closes the socket, and the close ends the ping.
    func testPingWithNoPongEndsWhenTheSocketCloses() async throws {
        let server = try LoopbackSyncServer(.webSocket(echo: false, answersPings: false))
        let port = try await server.start()
        defer { server.stop() }

        let socket = try await NetworkFrameworkSharedPlanSyncConnector()
            .connect(request: Self.request(port: port))
        let ping = Task { try await socket.ping() }
        // The server has the ping, and does not answer it.
        await server.waitForPing()
        await socket.close()
        do {
            try await ping.value
            XCTFail("No pong came, so the ping must not succeed")
        } catch {}
    }

    func testOnlyTextAndBinaryMessagesCarryASyncFrame() throws {
        let frame = Data("{}".utf8)
        for opcode in [NWProtocolWebSocket.Opcode.text, .binary] {
            XCTAssertEqual(
                try NetworkFrameworkSharedPlanSyncSocket.syncPayload(
                    data: frame, opcode: opcode, isComplete: true, error: nil
                ),
                frame
            )
        }
        for opcode in [NWProtocolWebSocket.Opcode.ping, .pong] {
            XCTAssertNil(try NetworkFrameworkSharedPlanSyncSocket.syncPayload(
                data: nil, opcode: opcode, isComplete: true, error: nil
            ))
        }
        // A close frame, an ended connection (no opcode), and a message
        // that is not complete end the receive.
        let ended: [(Data?, NWProtocolWebSocket.Opcode?, Bool)] = [
            (nil, .close, true),
            (nil, nil, true),
            (frame, .text, false),
            (nil, .text, true),
        ]
        for (data, opcode, isComplete) in ended {
            XCTAssertThrowsError(try NetworkFrameworkSharedPlanSyncSocket.syncPayload(
                data: data, opcode: opcode, isComplete: isComplete, error: nil
            ))
        }
        XCTAssertThrowsError(try NetworkFrameworkSharedPlanSyncSocket.syncPayload(
            data: frame, opcode: .text, isComplete: true, error: .posix(.ECONNRESET)
        ))
    }

    private static func request(port: UInt16) throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(
            URL(string: "ws://127.0.0.1:\(port)/api/v2/plans/test/sync")
        ))
        request.setValue("Bearer test", forHTTPHeaderField: "Authorization")
        return request
    }
}

/// A server on 127.0.0.1 with a port that the system picks.
final class LoopbackSyncServer: @unchecked Sendable {
    enum Behaviour {
        /// Completes the WebSocket upgrade. With `echo` it sends every text
        /// frame back, after a ping of its own with `pingsBeforeEcho`.
        /// With `answersPings` false it sends no pong.
        case webSocket(echo: Bool, pingsBeforeEcho: Bool = false, answersPings: Bool = true)
        /// Answers the upgrade request with this HTTP status and closes.
        case rejectUpgrade(status: Int)
    }

    private let behaviour: Behaviour
    private let listener: NWListener
    private let queue = DispatchQueue(label: "net.cominavi.tests.loopback-sync-server")
    private let lock = NSLock()
    private var connections: [NWConnection] = []
    private var startContinuation: CheckedContinuation<UInt16, any Error>?
    private var stopContinuation: CheckedContinuation<Void, Never>?
    private var pingCount = 0
    private var pingContinuation: CheckedContinuation<Void, Never>?

    init(_ behaviour: Behaviour) throws {
        self.behaviour = behaviour
        let parameters: NWParameters = .tcp
        if case .webSocket(_, _, let answersPings) = behaviour {
            let webSocket = NWProtocolWebSocket.Options(.version13)
            webSocket.autoReplyPing = answersPings
            parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        }
        // Loopback only: no firewall prompt, and nothing on the network
        // can reach the test server.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
    }

    /// Starts the listener and returns its port.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { startContinuation = continuation }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let port = self.listener.port?.rawValue ?? 0
                    self.lock.withLock { self.takeStartContinuation() }?
                        .resume(returning: port)
                case .failed(let error):
                    self.lock.withLock { self.takeStartContinuation() }?
                        .resume(throwing: error)
                case .cancelled:
                    self.lock.withLock { self.takeStartContinuation() }?
                        .resume(throwing: CancellationError())
                    let stopped = self.lock.withLock {
                        let continuation = self.stopContinuation
                        self.stopContinuation = nil
                        return continuation
                    }
                    stopped?.resume()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        let open = lock.withLock {
            let open = connections
            connections.removeAll()
            return open
        }
        open.forEach { $0.cancel() }
    }

    /// Stops the listener and returns once the port is closed.
    func stopAndWait() async {
        await withCheckedContinuation { continuation in
            lock.withLock { stopContinuation = continuation }
            stop()
        }
    }

    /// Returns once the server has received a ping.
    func waitForPing() async {
        await withCheckedContinuation { continuation in
            let received = lock.withLock {
                if pingCount > 0 { return true }
                pingContinuation = continuation
                return false
            }
            if received { continuation.resume() }
        }
    }

    private func takeStartContinuation() -> CheckedContinuation<UInt16, any Error>? {
        let continuation = startContinuation
        startContinuation = nil
        return continuation
    }

    private func accept(_ connection: NWConnection) {
        lock.withLock { connections.append(connection) }
        connection.start(queue: queue)
        switch behaviour {
        case .webSocket(let echo, let pingsBeforeEcho, _):
            receiveMessages(on: connection, echo: echo, pingsBeforeEcho: pingsBeforeEcho)
        case .rejectUpgrade(let status):
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
                _, _, _, _ in
                let response = "HTTP/1.1 \(status) Rejected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(
                    content: Data(response.utf8),
                    completion: .contentProcessed { _ in connection.cancel() }
                )
            }
        }
    }

    private func receiveMessages(
        on connection: NWConnection,
        echo: Bool,
        pingsBeforeEcho: Bool
    ) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard error == nil,
                  let metadata = context?.protocolMetadata(
                      definition: NWProtocolWebSocket.definition
                  ) as? NWProtocolWebSocket.Metadata
            else { return }
            if metadata.opcode == .ping, let self {
                let waiting = self.lock.withLock {
                    self.pingCount += 1
                    let continuation = self.pingContinuation
                    self.pingContinuation = nil
                    return continuation
                }
                waiting?.resume()
            }
            if echo, pingsBeforeEcho, metadata.opcode == .text {
                let ping = NWConnection.ContentContext(
                    identifier: "ping",
                    metadata: [NWProtocolWebSocket.Metadata(opcode: .ping)]
                )
                connection.send(
                    content: Data(),
                    contentContext: ping,
                    isComplete: true,
                    completion: .idempotent
                )
            }
            if echo, metadata.opcode == .text, let data {
                let reply = NWConnection.ContentContext(
                    identifier: "echo",
                    metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]
                )
                connection.send(
                    content: data,
                    contentContext: reply,
                    isComplete: true,
                    completion: .idempotent
                )
            }
            if metadata.opcode != .close {
                self?.receiveMessages(
                    on: connection,
                    echo: echo,
                    pingsBeforeEcho: pingsBeforeEcho
                )
            }
        }
    }
}
