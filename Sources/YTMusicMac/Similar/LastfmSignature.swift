import Foundation

/// Signs Last.fm write calls.
///
/// `api_sig` is MD5 over every parameter sorted by name, concatenated as
/// name+value with no separators, with the shared secret appended. Verified
/// against the live API before this was written: an `auth.getToken` signed this
/// way was accepted.
///
/// MD5 is Last.fm's choice, not ours — it is the only accepted signature scheme
/// for their API. It isn't being used as a security primitive here.
enum LastfmSignature {

    /// Excluded from the signature even when sent in the request. Signing
    /// `format` is the classic cause of error 13 ("Invalid method signature").
    private static let unsigned: Set<String> = ["format", "callback", "api_sig"]

    static func sign(_ params: [String: String], secret: String) -> String {
        let canonical = params
            .filter { !unsigned.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { $0.key + $0.value }
            .joined()
        return md5(canonical + secret)
    }

    /// Hashes over UTF-8 bytes, so non-ASCII titles sign correctly — the whole
    /// library here is Turkish, and hashing over anything else would reject
    /// exactly those scrobbles.
    static func md5(_ string: String) -> String {
        var a: UInt32 = 0x6745_2301
        var b: UInt32 = 0xefcd_ab89
        var c: UInt32 = 0x98ba_dcfe
        var d: UInt32 = 0x1032_5476

        var message = Array(string.utf8)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in 0..<8 { message.append(UInt8(truncatingIfNeeded: bitLength >> (8 * UInt64(i)))) }

        for chunkStart in stride(from: 0, to: message.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                let base = chunkStart + i * 4
                words[i] = UInt32(message[base])
                    | UInt32(message[base + 1]) << 8
                    | UInt32(message[base + 2]) << 16
                    | UInt32(message[base + 3]) << 24
            }

            var (aa, bb, cc, dd) = (a, b, c, d)
            for i in 0..<64 {
                var f: UInt32
                var g: Int
                switch i {
                case 0..<16:
                    f = (bb & cc) | (~bb & dd);      g = i
                case 16..<32:
                    f = (dd & bb) | (~dd & cc);      g = (5 * i + 1) % 16
                case 32..<48:
                    f = bb ^ cc ^ dd;                g = (3 * i + 5) % 16
                default:
                    f = cc ^ (bb | ~dd);             g = (7 * i) % 16
                }
                f = f &+ aa &+ Self.k[i] &+ words[g]
                aa = dd
                dd = cc
                cc = bb
                bb = bb &+ ((f << Self.shifts[i]) | (f >> (32 - Self.shifts[i])))
            }
            a = a &+ aa
            b = b &+ bb
            c = c &+ cc
            d = d &+ dd
        }

        return [a, b, c, d]
            .flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * UInt32($0))) } }
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// floor(abs(sin(i + 1)) * 2^32), the standard MD5 constants.
    private static let k: [UInt32] = (0..<64).map {
        UInt32(truncatingIfNeeded: Int64(abs(sin(Double($0 + 1))) * 4_294_967_296))
    }

    private static let shifts: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
    ]
}
