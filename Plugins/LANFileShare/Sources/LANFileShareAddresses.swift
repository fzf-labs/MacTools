import Darwin
import Foundation

struct LANInterfaceAddress: Equatable, Sendable, Identifiable {
    let interfaceName: String
    let address: String

    var id: String { "\(interfaceName)-\(address)" }
}

enum LANInterfaceAddresses {
    static func current() -> [LANInterfaceAddress] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }

        var found: [(name: String, address: String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = current.pointee.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_LOOPBACK) == 0,
                  let socketAddress = current.pointee.ifa_addr,
                  Int32(socketAddress.pointee.sa_family) == AF_INET
            else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                socketAddress,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            found.append((String(cString: current.pointee.ifa_name), String(decoding: bytes, as: UTF8.self)))
        }
        return shareable(found)
    }

    /// Keeps addresses another device on the same local network can open.
    /// Loopback, link-local, multicast, proxy fake-IP, and tunnel interfaces are omitted.
    static func shareable(_ interfaces: [(name: String, address: String)]) -> [LANInterfaceAddress] {
        var seen = Set<String>()
        return interfaces.compactMap { interface -> LANInterfaceAddress? in
            let name = interface.name
            guard !isIgnoredInterface(name), let octets = ipv4Octets(interface.address), isShareable(octets) else {
                return nil
            }
            let address = octets.map(String.init).joined(separator: ".")
            guard seen.insert("\(name) \(address)").inserted else { return nil }
            return LANInterfaceAddress(interfaceName: name, address: address)
        }
        .sorted { lhs, rhs in
            let leftRank = (networkRank(lhs.address), interfaceRank(lhs.interfaceName), lhs.interfaceName, lhs.address)
            let rightRank = (networkRank(rhs.address), interfaceRank(rhs.interfaceName), rhs.interfaceName, rhs.address)
            return leftRank < rightRank
        }
    }

    static func ipv4Octets(_ address: String) -> [UInt8]? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard part.count <= 3, let value = UInt8(part) else { return nil }
            if part.count > 1, part.hasPrefix("0") { return nil }
            octets.append(value)
        }
        return octets
    }

    private static func isShareable(_ octets: [UInt8]) -> Bool {
        if octets[0] == 0 || octets[0] == 127 || octets[0] >= 224 { return false }
        if octets[0] == 169, octets[1] == 254 { return false }
        // 198.18.0.0/15 is reserved for benchmarking and used by proxy TUN fake-IP.
        if octets[0] == 198 && (octets[1] == 18 || octets[1] == 19) { return false }
        return true
    }

    private static func isIgnoredInterface(_ name: String) -> Bool {
        let prefixes = ["lo", "awdl", "llw", "gif", "stf", "pktap", "anpi", "ap", "utun", "ipsec", "ppp", "tap", "tun", "wg"]
        return prefixes.contains { name == $0 || name.hasPrefix($0) }
    }

    private static func networkRank(_ address: String) -> Int {
        guard let octets = ipv4Octets(address) else { return 3 }
        if octets[0] == 10 || octets[0] == 192 && octets[1] == 168 || octets[0] == 172 && (16...31).contains(Int(octets[1])) {
            return 0
        }
        if octets[0] == 100, (64...127).contains(Int(octets[1])) { return 1 }
        return 2
    }

    private static func interfaceRank(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name.hasPrefix("en") { return 1 }
        if name.hasPrefix("bridge") { return 2 }
        return 3
    }
}
