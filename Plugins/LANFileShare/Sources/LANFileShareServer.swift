import Foundation
import Network
import OSLog

enum LANFileShareServerError: Error {
    case failedToBind
    case stopped
}

/// Serves the selected files over HTTP on the local network.
///
/// There is no account or password. Anyone who can open the address can download
/// the current selection until sharing stops.
final class LANFileShareServer: @unchecked Sendable {
    let catalog: LANShareCatalog
    var onUnexpectedStop: (@Sendable () -> Void)?

    private let queue = DispatchQueue(label: "cc.ggbond.mactools.lan-file-share")
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools",
        category: "LANFileShare"
    )
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var activeCount = 0
    private let connectionLimit = 32
    private var pendingStart: CheckedContinuation<UInt16, Error>?
    private var didBecomeReady = false

    init(catalog: LANShareCatalog) {
        self.catalog = catalog
    }

    func start(port: UInt16, localOnly: Bool) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.startOnQueue(port: port, localOnly: localOnly, continuation: continuation)
            }
        }
    }

    func stop() {
        queue.sync { stopOnQueue() }
    }

    private func startOnQueue(
        port: UInt16,
        localOnly: Bool,
        continuation: CheckedContinuation<UInt16, Error>
    ) {
        stopOnQueue()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.acceptLocalOnly = localOnly
        if let internet = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            internet.version = .v4
        }

        do {
            let listener: NWListener
            if port == 0 {
                listener = try NWListener(using: parameters)
            } else {
                guard let endpoint = NWEndpoint.Port(rawValue: port) else {
                    continuation.resume(throwing: LANFileShareServerError.failedToBind)
                    return
                }
                listener = try NWListener(using: parameters, on: endpoint)
            }
            self.listener = listener
            pendingStart = continuation
            didBecomeReady = false
            listener.stateUpdateHandler = { [weak self] state in
                self?.handle(state)
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        } catch {
            logger.error("Unable to listen for LAN file sharing: \(error.localizedDescription, privacy: .public)")
            continuation.resume(throwing: LANFileShareServerError.failedToBind)
        }
    }

    private func handle(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue else {
                failStart(LANFileShareServerError.failedToBind)
                return
            }
            didBecomeReady = true
            succeedStart(port)
        case .failed, .waiting:
            logger.error("LAN file share listener stopped")
            let notify = didBecomeReady
            failStart(LANFileShareServerError.failedToBind)
            listener?.cancel()
            listener = nil
            didBecomeReady = false
            if notify { onUnexpectedStop?() }
        case .cancelled:
            failStart(LANFileShareServerError.stopped)
        default:
            break
        }
    }

    private func succeedStart(_ port: UInt16) {
        guard let continuation = pendingStart else { return }
        pendingStart = nil
        continuation.resume(returning: port)
    }

    private func failStart(_ error: Error) {
        guard let continuation = pendingStart else { return }
        pendingStart = nil
        continuation.resume(throwing: error)
    }

    private func stopOnQueue() {
        listener?.cancel()
        listener = nil
        didBecomeReady = false
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        activeCount = 0
        failStart(LANFileShareServerError.stopped)
    }

    private func accept(_ connection: NWConnection) {
        if activeCount >= connectionLimit {
            reject(connection)
            return
        }
        activeCount += 1
        connections[ObjectIdentifier(connection)] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.finish(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHeader(connection, buffer: Data())
    }

    private func reject(_ connection: NWConnection) {
        let body = Data("Busy\n".utf8)
        let header = LANFileShareHTTP.headerData(status: 503, headers: [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": String(body.count),
        ])
        connection.start(queue: queue)
        var response = header
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func receiveHeader(_ connection: NWConnection, buffer: Data) {
        if buffer.count > 8 * 1024 {
            sendMessage(connection, status: 400, text: "Bad request")
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.finish(connection)
                return
            }
            var next = buffer
            if let data { next.append(data) }
            if let separator = next.range(of: Data("\r\n\r\n".utf8)) {
                let header = next.subdata(in: next.startIndex..<separator.lowerBound)
                guard let text = String(data: header, encoding: .utf8), let request = LANHTTPRequest.parse(text) else {
                    self.sendMessage(connection, status: 400, text: "Bad request")
                    return
                }
                self.respond(connection, to: request)
                return
            }
            if isComplete || next.count > 8 * 1024 {
                self.finish(connection)
                return
            }
            self.receiveHeader(connection, buffer: next)
        }
    }

    private func respond(_ connection: NWConnection, to request: LANHTTPRequest) {
        let plan = LANFileShareHTTP.plan(for: request, files: catalog.snapshot())
        let header = LANFileShareHTTP.headerData(status: plan.status, headers: plan.headers)
        send(connection, data: header) {
            self.writeBody(connection, plan: plan)
        }
    }

    private func writeBody(_ connection: NWConnection, plan: LANHTTPResponsePlan) {
        switch plan {
        case let .bytes(_, _, body):
            guard !body.isEmpty else {
                finish(connection)
                return
            }
            send(connection, data: body) { self.finish(connection) }
        case let .file(_, _, url, offset, length):
            guard length > 0 else {
                finish(connection)
                return
            }
            do {
                let handle = try LANFileHandle.open(url)
                try handle.seek(toOffset: offset)
                pumpFile(connection, handle: handle, remaining: length)
            } catch {
                finish(connection)
            }
        case let .zip(_, members, _):
            pumpZip(connection, stream: LANZipStream(members: members))
        }
    }

    private func pumpFile(_ connection: NWConnection, handle: FileHandle, remaining: UInt64) {
        guard remaining > 0 else {
            try? handle.close()
            finish(connection)
            return
        }
        do {
            let count = Int(min(64 * 1024, remaining))
            guard let data = try handle.read(upToCount: count), !data.isEmpty else {
                try? handle.close()
                finish(connection)
                return
            }
            send(connection, data: data) {
                self.pumpFile(connection, handle: handle, remaining: remaining - UInt64(data.count))
            }
        } catch {
            try? handle.close()
            finish(connection)
        }
    }

    private func pumpZip(_ connection: NWConnection, stream: LANZipStream) {
        do {
            guard let chunk = try stream.nextChunk() else {
                finish(connection)
                return
            }
            send(connection, data: chunk) { self.pumpZip(connection, stream: stream) }
        } catch {
            logger.error("LAN file share could not read a selected file")
            finish(connection)
        }
    }

    private func sendMessage(_ connection: NWConnection, status: Int, text: String) {
        let body = Data(text.utf8)
        let header = LANFileShareHTTP.headerData(status: status, headers: [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": String(body.count),
        ])
        var response = header
        response.append(body)
        send(connection, data: response) { self.finish(connection) }
    }

    private func send(_ connection: NWConnection, data: Data, next: @escaping @Sendable () -> Void) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.finish(connection)
                return
            }
            next()
        })
    }

    private func finish(_ connection: NWConnection) {
        guard connections.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        activeCount = max(0, activeCount - 1)
        connection.cancel()
    }
}
