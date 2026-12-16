import CoreGraphics
import Foundation
import Network

/// Zero-dependency localhost WebSocket server (`ws://127.0.0.1:41923`) using Apple's Network.framework.
/// Streams live gaze coordinates and hint trigger commands to the companion Gaze Chrome extension.
final class ChromeBridgeServer {
    static let defaultPort: UInt16 = 41923

    private let queue = DispatchQueue(label: "com.squaredorito.gaze.chromebridge", qos: .userInteractive)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var lastGazeBroadcast: CFAbsoluteTime = 0

    var onStatusChange: ((Bool, Int) -> Void)?
    var onClientEvent: ((String) -> Void)?

    func start(port: UInt16 = defaultPort) {
        queue.async { [weak self] in
            guard let self, self.listener == nil else { return }

            let wsOptions = NWProtocolWebSocket.Options()
            wsOptions.autoReplyPing = true

            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: .ipv4(.loopback),
                port: NWEndpoint.Port(rawValue: port) ?? 41923
            )
            params.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

            do {
                let listener = try NWListener(using: params)
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.notifyStatus(listening: true)
                    case .failed, .cancelled:
                        self.notifyStatus(listening: false)
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] conn in
                    self?.accept(conn)
                }
                listener.start(queue: self.queue)
                self.listener = listener
            } catch {
                self.notifyStatus(listening: false)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            for conn in self.connections.values {
                conn.cancel()
            }
            self.connections.removeAll()
            self.notifyStatus(listening: false)
        }
    }

    func broadcastGaze(point: CGPoint, radius: CGFloat, screenSize: CGSize) {
        let now = CFAbsoluteTimeGetCurrent()
        // Throttle stream to ~20Hz so Chrome stays feather-light
        guard now - lastGazeBroadcast >= 0.05 else { return }
        lastGazeBroadcast = now

        let payload: [String: Any] = [
            "type": "gaze",
            "x": Double(point.x),
            "y": Double(point.y),
            "radius": Double(radius),
            "screenWidth": Double(screenSize.width),
            "screenHeight": Double(screenSize.height)
        ]
        broadcast(json: payload)
    }

    func broadcastShowHints(point: CGPoint, radius: CGFloat) {
        broadcast(json: [
            "type": "showHints",
            "x": Double(point.x),
            "y": Double(point.y),
            "radius": Double(radius)
        ])
    }

    func broadcastHideHints() {
        broadcast(json: ["type": "hideHints"])
    }

    func broadcastTriggerKey(_ key: String) {
        broadcast(json: [
            "type": "triggerKey",
            "key": key
        ])
    }

    private func accept(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        connections[id] = conn

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.notifyStatus(listening: true)
                self.receiveNext(on: conn)
            case .failed, .cancelled:
                self.connections.removeValue(forKey: id)
                self.notifyStatus(listening: self.listener != nil)
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func receiveNext(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let text = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async {
                    self.onClientEvent?(text)
                }
            }
            if error == nil {
                self.receiveNext(on: conn)
            } else {
                conn.cancel()
            }
        }
    }

    private func broadcast(json: [String: Any]) {
        queue.async { [weak self] in
            guard let self, !self.connections.isEmpty else { return }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "gaze-ws", metadata: [metadata])
            for conn in self.connections.values {
                conn.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
            }
        }
    }

    private func notifyStatus(listening: Bool) {
        let count = connections.count
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(listening, count)
        }
    }
}
