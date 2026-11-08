import CommonCrypto
import CryptoKit
import Foundation

enum TextHashDigests {
    static func md5(_ data: Data) -> Data { Data(Insecure.MD5.hash(data: data)) }
    static func sha1(_ data: Data) -> Data { Data(Insecure.SHA1.hash(data: data)) }
    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    static func sha384(_ data: Data) -> Data { Data(SHA384.hash(data: data)) }
    static func sha512(_ data: Data) -> Data { Data(SHA512.hash(data: data)) }

    static func sha224(_ data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_SHA224(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return Data(digest)
    }

    /// SHA-3 as specified by FIPS 202. The `0x06` domain byte keeps this distinct from raw Keccak.
    static func sha3(_ data: Data, outputBytes: Int) -> Data {
        var stream = SHA3Stream(outputBytes: outputBytes)
        stream.update(data)
        return stream.finalize()
    }

    static func ripemd160(_ data: Data) -> Data {
        var stream = RIPEMD160Stream()
        stream.update(data)
        return stream.finalize()
    }

    static func makeFileHasher() -> TextHashFileHasher {
        TextHashFileHasher()
    }

    private static func xor(_ block: Data, into state: inout [UInt64]) {
        var lane = 0
        var index = 0
        while index < block.count {
            var value: UInt64 = 0
            var shift = 0
            while shift < 64 && index < block.count {
                value |= UInt64(block[index]) << shift
                shift += 8
                index += 1
            }
            state[lane] ^= value
            lane += 1
        }
    }

    private static func squeeze(_ state: [UInt64], outputBytes: Int) -> Data {
        var output = Data(capacity: outputBytes)
        for index in 0..<outputBytes {
            let lane = state[index / 8]
            output.append(UInt8(truncatingIfNeeded: lane >> ((index % 8) * 8)))
        }
        return output
    }

    private static func permute(_ state: inout [UInt64]) {
        for round in 0..<24 {
            var columns = [UInt64](repeating: 0, count: 5)
            for x in 0..<5 {
                columns[x] = state[x] ^ state[x + 5] ^ state[x + 10] ^ state[x + 15] ^ state[x + 20]
            }
            for index in 0..<25 {
                let x = index % 5
                let mixed = columns[(x + 4) % 5] ^ rotateLeft(columns[(x + 1) % 5], 1)
                state[index] ^= mixed
            }

            var rotated = [UInt64](repeating: 0, count: 25)
            for x in 0..<5 {
                for y in 0..<5 {
                    let destinationX = y
                    let destinationY = (2 * x + 3 * y) % 5
                    rotated[destinationX + 5 * destinationY] = rotateLeft(state[x + 5 * y], rotation[x][y])
                }
            }
            for x in 0..<5 {
                for y in 0..<5 {
                    let index = x + 5 * y
                    let notNext = ~rotated[((x + 1) % 5) + 5 * y]
                    state[index] = rotated[index] ^ (notNext & rotated[((x + 2) % 5) + 5 * y])
                }
            }
            state[0] ^= roundConstants[round]
        }
    }

    private static func rotateLeft(_ value: UInt64, _ shift: Int) -> UInt64 {
        guard shift != 0 else { return value }
        return (value << shift) | (value >> (64 - shift))
    }

    private static let rotation: [[Int]] = [
        [0, 36, 3, 41, 18],
        [1, 44, 10, 45, 2],
        [62, 6, 43, 15, 61],
        [28, 55, 25, 21, 56],
        [27, 20, 39, 8, 14],
    ]

    private static let roundConstants: [UInt64] = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
        0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
        0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
        0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
        0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
        0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
    ]

    private static func words(_ data: Data, offset: Int) -> [UInt32] {
        let bytes = [UInt8](data)
        return (0..<16).map { index in
            let start = offset + index * 4
            return UInt32(bytes[start])
                | (UInt32(bytes[start + 1]) << 8)
                | (UInt32(bytes[start + 2]) << 16)
                | (UInt32(bytes[start + 3]) << 24)
        }
    }

    private static func compress(_ hash: inout [UInt32], _ block: [UInt32]) {
        var leftA = hash[0], leftB = hash[1], leftC = hash[2], leftD = hash[3], leftE = hash[4]
        var rightA = hash[0], rightB = hash[1], rightC = hash[2], rightD = hash[3], rightE = hash[4]
        for index in 0..<80 {
            let left = rotateLeft(leftA &+ leftFunction(index, leftB, leftC, leftD) &+ block[leftIndex[index]] &+ leftConstant(index), leftShift[index]) &+ leftE
            leftA = leftE
            leftE = leftD
            leftD = rotateLeft(leftC, 10)
            leftC = leftB
            leftB = left

            let right = rotateLeft(rightA &+ rightFunction(index, rightB, rightC, rightD) &+ block[rightIndex[index]] &+ rightConstant(index), rightShift[index]) &+ rightE
            rightA = rightE
            rightE = rightD
            rightD = rotateLeft(rightC, 10)
            rightC = rightB
            rightB = right
        }
        let next = hash[1] &+ leftC &+ rightD
        hash[1] = hash[2] &+ leftD &+ rightE
        hash[2] = hash[3] &+ leftE &+ rightA
        hash[3] = hash[4] &+ leftA &+ rightB
        hash[4] = hash[0] &+ leftB &+ rightC
        hash[0] = next
    }

    private static func rotateLeft(_ value: UInt32, _ shift: Int) -> UInt32 {
        (value << shift) | (value >> (32 - shift))
    }

    private static func leftFunction(_ index: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        switch index {
        case 0..<16: x ^ y ^ z
        case 16..<32: (x & y) | (~x & z)
        case 32..<48: (x | ~y) ^ z
        case 48..<64: (x & z) | (y & ~z)
        default: x ^ (y | ~z)
        }
    }

    private static func rightFunction(_ index: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        switch index {
        case 0..<16: x ^ (y | ~z)
        case 16..<32: (x & z) | (y & ~z)
        case 32..<48: (x | ~y) ^ z
        case 48..<64: (x & y) | (~x & z)
        default: x ^ y ^ z
        }
    }

    private static func leftConstant(_ index: Int) -> UInt32 {
        switch index {
        case 0..<16: 0x00000000
        case 16..<32: 0x5A827999
        case 32..<48: 0x6ED9EBA1
        case 48..<64: 0x8F1BBCDC
        default: 0xA953FD4E
        }
    }

    private static func rightConstant(_ index: Int) -> UInt32 {
        switch index {
        case 0..<16: 0x50A28BE6
        case 16..<32: 0x5C4DD124
        case 32..<48: 0x6D703EF3
        case 48..<64: 0x7A6D76E9
        default: 0
        }
    }

    private static let leftIndex = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8,
        3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12,
        1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2,
        4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13,
    ]
    private static let rightIndex = [
        5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12,
        6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12, 4, 9, 1, 2,
        15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13,
        8, 6, 4, 1, 3, 11, 15, 0, 5, 12, 2, 13, 9, 7, 10, 14,
        12, 15, 10, 4, 1, 5, 8, 7, 6, 2, 13, 14, 0, 3, 9, 11,
    ]
    private static let leftShift = [
        11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8,
        7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13, 12,
        11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5,
        11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12,
        9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6,
    ]
    private static let rightShift = [
        8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6,
        9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13, 11,
        9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5,
        15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8,
        8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11,
    ]

    fileprivate struct SHA3Stream {
        let outputBytes: Int
        let rate: Int
        var state = [UInt64](repeating: 0, count: 25)
        var buffer: [UInt8] = []

        init(outputBytes: Int) {
            self.outputBytes = outputBytes
            rate = 200 - outputBytes * 2
        }

        mutating func update(_ data: Data) {
            guard !data.isEmpty else { return }
            var incoming = [UInt8](data)
            if !buffer.isEmpty {
                let needed = rate - buffer.count
                if incoming.count < needed {
                    buffer.append(contentsOf: incoming)
                    return
                }
                buffer.append(contentsOf: incoming.prefix(needed))
                absorb(Data(buffer))
                buffer.removeAll(keepingCapacity: true)
                incoming.removeFirst(needed)
            }
            var offset = 0
            while offset + rate <= incoming.count {
                absorb(Data(incoming[offset..<(offset + rate)]))
                offset += rate
            }
            if offset < incoming.count {
                buffer.append(contentsOf: incoming[offset...])
            }
        }

        mutating func finalize() -> Data {
            var block = [UInt8](repeating: 0, count: rate)
            for (index, byte) in buffer.enumerated() where index < rate {
                block[index] = byte
            }
            block[buffer.count] = 0x06
            block[rate - 1] |= 0x80
            absorb(Data(block))
            return squeeze(state, outputBytes: outputBytes)
        }

        private mutating func absorb(_ block: Data) {
            xor(block, into: &state)
            permute(&state)
        }
    }

    fileprivate struct RIPEMD160Stream {
        var hash: [UInt32] = [
            0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0,
        ]
        var buffer = Data()
        var total: UInt64 = 0

        mutating func update(_ data: Data) {
            guard !data.isEmpty else { return }
            total += UInt64(data.count)
            buffer.append(data)
            var offset = 0
            while offset + 64 <= buffer.count {
                compress(&hash, words(buffer, offset: offset))
                offset += 64
            }
            if offset > 0 {
                buffer = Data(buffer.dropFirst(offset))
            }
        }

        mutating func finalize() -> Data {
            var padded = buffer
            padded.append(0x80)
            while padded.count % 64 != 56 {
                padded.append(0)
            }
            var length = (total * 8).littleEndian
            withUnsafeBytes(of: &length) { padded.append(contentsOf: $0) }
            var offset = 0
            while offset < padded.count {
                compress(&hash, words(padded, offset: offset))
                offset += 64
            }
            var output = Data(capacity: 20)
            for value in hash {
                output.append(UInt8(truncatingIfNeeded: value))
                output.append(UInt8(truncatingIfNeeded: value >> 8))
                output.append(UInt8(truncatingIfNeeded: value >> 16))
                output.append(UInt8(truncatingIfNeeded: value >> 24))
            }
            return output
        }
    }
}

/// One streaming pass over every text-hash algorithm.
final class TextHashFileHasher {
    private var md5 = Insecure.MD5()
    private var sha1 = Insecure.SHA1()
    private var sha224 = CC_SHA256_CTX()
    private var sha256 = SHA256()
    private var sha384 = SHA384()
    private var sha512 = SHA512()
    private var sha3_256 = TextHashDigests.SHA3Stream(outputBytes: 32)
    private var sha3_512 = TextHashDigests.SHA3Stream(outputBytes: 64)
    private var ripemd = TextHashDigests.RIPEMD160Stream()
    private(set) var byteCount: UInt64 = 0

    init() {
        CC_SHA224_Init(&sha224)
    }

    func update(_ data: Data) {
        guard !data.isEmpty else { return }
        byteCount += UInt64(data.count)
        md5.update(data: data)
        sha1.update(data: data)
        data.withUnsafeBytes { buffer in
            _ = CC_SHA224_Update(&sha224, buffer.baseAddress, CC_LONG(data.count))
        }
        sha256.update(data: data)
        sha384.update(data: data)
        sha512.update(data: data)
        sha3_256.update(data)
        sha3_512.update(data)
        ripemd.update(data)
    }

    func finalize() -> TextHashResult {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        CC_SHA224_Final(&digest, &sha224)
        return TextHashResult(digests: [
            TextHashDigest(algorithm: .md5, bytes: Data(md5.finalize())),
            TextHashDigest(algorithm: .sha1, bytes: Data(sha1.finalize())),
            TextHashDigest(algorithm: .sha224, bytes: Data(digest)),
            TextHashDigest(algorithm: .sha256, bytes: Data(sha256.finalize())),
            TextHashDigest(algorithm: .sha384, bytes: Data(sha384.finalize())),
            TextHashDigest(algorithm: .sha512, bytes: Data(sha512.finalize())),
            TextHashDigest(algorithm: .sha3_256, bytes: sha3_256.finalize()),
            TextHashDigest(algorithm: .sha3_512, bytes: sha3_512.finalize()),
            TextHashDigest(algorithm: .ripemd160, bytes: ripemd.finalize()),
        ])
    }
}
