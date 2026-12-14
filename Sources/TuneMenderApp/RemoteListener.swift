import AppKit
import Network
import Security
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

    /// The listener can use only a trusted server identity for this exact private address.
    /// No default identity, certificate exceptions, key export or creation of trust settings.
    func serverIdentity() -> sec_identity_t? {
        let query = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true] as CFDictionary
        var match: CFTypeRef?
        guard SecItemCopyMatching(query, &match) == errSecSuccess, let identities = match as? [SecIdentity] else { return nil }
        for identity in identities {
            var certificate: SecCertificate?, trust: SecTrust?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
                  SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, address as CFString), &trust) == errSecSuccess,
                  let trust, SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
                  SecTrustEvaluateWithError(trust, nil) else { continue }
            return sec_identity_create(identity)
        }
        return nil
    }
}

@MainActor
final class RemoteListener {
    let lan: RemoteLAN
    private let listener: NWListener
    private var connections = [ObjectIdentifier: NWConnection]()
    private var active = true
    private var host: String { "\(lan.address):\(listener.port?.rawValue ?? 0)" }
    private let handle: (RemoteRequest, String) async -> (Int, Data)
    private let ready: (String?) -> Void

    init?(_ lan: RemoteLAN, identity: sec_identity_t,
          ready: @escaping (String?) -> Void,
          handle: @escaping (RemoteRequest, String) async -> (Int, Data)) {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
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
                case .ready: self.ready("https://" + self.host + "/")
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
        guard connections.count < 24, case .hostPort(let peer, _) = connection.endpoint,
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
                guard let fragment, error == nil else { self.close(connection); return }
                let data = bytes + fragment
                switch RemoteRequest.parse(data, host: self.host) {
                case .incomplete where !done: self.receive(connection, from: peer, bytes: data)
                case .ready(let request):
                    let (status, body) = await self.handle(request, peer)
                    guard self.active, self.connections[ObjectIdentifier(connection)] != nil else { return }
                    let type = request.route == .page ? "text/html" : "application/json"
                    let policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
                    let headers = ["HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")",
                                   "Content-Type: \(type); charset=utf-8", "Content-Length: \(body.count)",
                                   "Cache-Control: no-store", "Content-Security-Policy: \(policy)",
                                   "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer", "Connection: close"]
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
