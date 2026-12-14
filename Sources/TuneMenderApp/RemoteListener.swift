import AppKit
import Network
import TuneMenderCore

struct RemoteLAN: Hashable {
    let name, address: String
    let interface: NWInterface

    static func choices(_ path: NWPath) -> [Self] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result = [Self]()
        var cursor = list
        while let current = cursor {
            let item = current.pointee
            cursor = item.ifa_next
            guard let socket = item.ifa_addr, socket.pointee.sa_family == AF_INET,
                  let match = path.availableInterfaces.first(where: {
                      $0.name == String(cString: item.ifa_name) && ($0.type == .wifi || $0.type == .wiredEthernet)
                  }) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: buffer)
            if RemotePairing.privateIP(ip) { result.append(Self(name: match.name, address: ip, interface: match)) }
        }
        return result
    }
}

@MainActor
final class RemoteListener {
    let lan: RemoteLAN
    private let listener: NWListener
    private var connections = [ObjectIdentifier: NWConnection]()
    private var active = true
    private var endpoint: RemoteEndpoint?
    private let handle: (RemoteRequest, String) async -> (Int, Data)
    private let ready: (String?) -> Void

    init?(_ lan: RemoteLAN,
          ready: @escaping (String?) -> Void,
          handle: @escaping (RemoteRequest, String) async -> (Int, Data)) {
        guard RemotePairing.privateIP(lan.address) else { return nil }
        let parameters = NWParameters.tcp
        parameters.requiredInterface = lan.interface
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(lan.address), port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.lan = lan
        self.listener = listener
        self.ready = ready
        self.handle = handle
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.active else { return }
                switch state {
                case .ready:
                    guard let port = self.listener.port,
                          let endpoint = RemoteEndpoint(address: self.lan.address, port: port.rawValue) else {
                        self.ready(nil)
                        return
                    }
                    self.endpoint = endpoint
                    self.ready(endpoint.page)
                case .failed, .waiting: self.ready(nil)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.active else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        active = false
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard endpoint != nil, connections.count < 24, case .hostPort(let peer, _) = connection.endpoint,
              case .ipv4(let ip) = peer else {
            connection.cancel()
            return
        }
        let address = ip.rawValue.map(String.init).joined(separator: ".")
        guard RemotePairing.privateIP(address) else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.start(queue: .main)
        receive(connection, from: address, bytes: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak connection] in
            if let connection { self?.close(connection) }
        }
    }

    private func close(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    private func receive(_ connection: NWConnection, from peer: String, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] fragment, _, done, error in
            Task { @MainActor in
                guard let self, self.active else { connection.cancel(); return }
                guard let endpoint = self.endpoint, let fragment, error == nil else { self.close(connection); return }
                let data = bytes + fragment
                switch RemoteRequest.parse(data, endpoint: endpoint) {
                case .incomplete where !done: self.receive(connection, from: peer, bytes: data)
                case .ready(let request):
                    let (status, body) = await self.handle(request, peer)
                    guard self.active, self.connections[ObjectIdentifier(connection)] != nil else { return }
                    let type = request.route == .page ? "text/html" : "application/json"
                    let policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
                    let headers = ["HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")",
                                   "Content-Type: \(type); charset=utf-8", "Content-Length: \(body.count)",
                                   "Cache-Control: no-store", "Content-Security-Policy: \(policy)",
                                   "X-Content-Type-Options: nosniff", "Referrer-Policy: same-origin", "Connection: close"]
                    let response = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
                    connection.send(content: response, completion: .contentProcessed { [weak self] _ in
                        Task { @MainActor in self?.close(connection) }
                    })
                default: self.close(connection)
                }
            }
        }
    }
}
