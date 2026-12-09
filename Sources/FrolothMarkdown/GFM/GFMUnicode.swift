import Foundation

enum GFMUnicode {
    static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0B || byte == 0x0C || byte == 0x0D
    }

    static func isSpaceOrTab(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09
    }

    static func isASCIIPunctuation(_ byte: UInt8) -> Bool {
        (byte >= 0x21 && byte <= 0x2F)
            || (byte >= 0x3A && byte <= 0x40)
            || (byte >= 0x5B && byte <= 0x60)
            || (byte >= 0x7B && byte <= 0x7E)
    }

    static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }

    static func isASCIIDigit(_ byte: UInt8) -> Bool {
        byte >= 0x30 && byte <= 0x39
    }

    static func isASCIIAlnum(_ byte: UInt8) -> Bool {
        isASCIIAlpha(byte) || isASCIIDigit(byte)
    }

    static func isASCIIHexDigit(_ byte: UInt8) -> Bool {
        isASCIIDigit(byte)
            || (byte >= 0x41 && byte <= 0x46)
            || (byte >= 0x61 && byte <= 0x66)
    }

    static func isUnicodeWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x80 {
            return v == 0x20 || v == 0x09 || v == 0x0A || v == 0x0C || v == 0x0D
        }
        return v == 0xA0 || scalar.properties.generalCategory == .spaceSeparator
    }

    static func isUnicodePunctuation(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x80 {
            return isASCIIPunctuation(UInt8(v))
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .closePunctuation,
             .finalPunctuation, .initialPunctuation, .otherPunctuation, .openPunctuation:
            return true
        default:
            return false
        }
    }

    /// Decodes UTF-8 slice replacing ASCII NUL (`0x00`) with `U+FFFD`.
    static func decodeTextReplacingNUL(_ bytes: ArraySlice<UInt8>) -> String {
        guard bytes.contains(0) else {
            return String(decoding: bytes, as: UTF8.self)
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 8)
        for byte in bytes {
            if byte == 0 {
                out.append(contentsOf: [0xEF, 0xBF, 0xBD])
            } else {
                out.append(byte)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func scalar(in bytes: [UInt8], at index: Int) -> (scalar: Unicode.Scalar, length: Int) {
        let b0 = bytes[index]
        if b0 < 0x80 {
            return (b0 == 0 ? "\u{FFFD}" : Unicode.Scalar(b0), 1)
        }
        let count = bytes.count
        if b0 >= 0xC2 && b0 <= 0xDF && index + 1 < count {
            let b1 = bytes[index + 1]
            if (b1 & 0xC0) == 0x80 {
                let cp = (UInt32(b0 & 0x1F) << 6) | UInt32(b1 & 0x3F)
                return (Unicode.Scalar(cp) ?? "\u{FFFD}", 2)
            }
        } else if b0 >= 0xE0 && b0 <= 0xEF && index + 2 < count {
            let b1 = bytes[index + 1]
            let b2 = bytes[index + 2]
            if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 {
                let cp = (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(b2 & 0x3F)
                if cp >= 0x800, let sc = Unicode.Scalar(cp) {
                    return (sc, 3)
                }
            }
        } else if b0 >= 0xF0 && b0 <= 0xF4 && index + 3 < count {
            let b1 = bytes[index + 1]
            let b2 = bytes[index + 2]
            let b3 = bytes[index + 3]
            if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 {
                let cp = (UInt32(b0 & 0x07) << 18)
                    | (UInt32(b1 & 0x3F) << 12)
                    | (UInt32(b2 & 0x3F) << 6)
                    | UInt32(b3 & 0x3F)
                if cp >= 0x10000, cp <= 0x10FFFF, let sc = Unicode.Scalar(cp) {
                    return (sc, 4)
                }
            }
        }
        return ("\u{FFFD}", 1)
    }

    static func scalarBefore(in bytes: [UInt8], index: Int) -> Unicode.Scalar {
        guard index > 0 else { return " " }
        var start = index - 1
        if bytes[start] < 0x80 {
            let b = bytes[start]
            return b == 0 ? "\u{FFFD}" : Unicode.Scalar(b)
        }
        let minStart = max(0, index - 4)
        while start > minStart && (bytes[start] & 0xC0) == 0x80 {
            start -= 1
        }
        return scalar(in: bytes, at: start).scalar
    }

    static func scalarAt(in bytes: [UInt8], index: Int) -> Unicode.Scalar {
        guard index < bytes.count else { return " " }
        return scalar(in: bytes, at: index).scalar
    }

    // MARK: - Unicode Case Folding

    private static let singleFoldRanges: [(UInt32, Int, Int, Int32)] = [
        (0x0041, 26, 1, 32),
        (0x00B5, 1, 1, 775),
        (0x00C0, 23, 1, 32),
        (0x00D8, 7, 1, 32),
        (0x0100, 24, 2, 1),
        (0x0132, 3, 2, 1),
        (0x0139, 8, 2, 1),
        (0x014A, 23, 2, 1),
        (0x0178, 1, 1, -121),
        (0x0179, 3, 2, 1),
        (0x017F, 1, 1, -268),
        (0x0181, 1, 1, 210),
        (0x0182, 2, 2, 1),
        (0x0186, 1, 1, 206),
        (0x0187, 1, 1, 1),
        (0x0189, 2, 1, 205),
        (0x018B, 1, 1, 1),
        (0x018E, 1, 1, 79),
        (0x018F, 1, 1, 202),
        (0x0190, 1, 1, 203),
        (0x0191, 1, 1, 1),
        (0x0193, 1, 1, 205),
        (0x0194, 1, 1, 207),
        (0x0196, 1, 1, 211),
        (0x0197, 1, 1, 209),
        (0x0198, 1, 1, 1),
        (0x019C, 1, 1, 211),
        (0x019D, 1, 1, 213),
        (0x019F, 1, 1, 214),
        (0x01A0, 3, 2, 1),
        (0x01A6, 1, 1, 218),
        (0x01A7, 1, 1, 1),
        (0x01A9, 1, 1, 218),
        (0x01AC, 1, 1, 1),
        (0x01AE, 1, 1, 218),
        (0x01AF, 1, 1, 1),
        (0x01B1, 2, 1, 217),
        (0x01B3, 2, 2, 1),
        (0x01B7, 1, 1, 219),
        (0x01B8, 1, 1, 1),
        (0x01BC, 1, 1, 1),
        (0x01C4, 1, 1, 2),
        (0x01C5, 1, 1, 1),
        (0x01C7, 1, 1, 2),
        (0x01C8, 1, 1, 1),
        (0x01CA, 1, 1, 2),
        (0x01CB, 9, 2, 1),
        (0x01DE, 9, 2, 1),
        (0x01F1, 1, 1, 2),
        (0x01F2, 2, 2, 1),
        (0x01F6, 1, 1, -97),
        (0x01F7, 1, 1, -56),
        (0x01F8, 20, 2, 1),
        (0x0220, 1, 1, -130),
        (0x0222, 9, 2, 1),
        (0x023A, 1, 1, 10795),
        (0x023B, 1, 1, 1),
        (0x023D, 1, 1, -163),
        (0x023E, 1, 1, 10792),
        (0x0241, 1, 1, 1),
        (0x0243, 1, 1, -195),
        (0x0244, 1, 1, 69),
        (0x0245, 1, 1, 71),
        (0x0246, 5, 2, 1),
        (0x0345, 1, 1, 116),
        (0x0370, 2, 2, 1),
        (0x0376, 1, 1, 1),
        (0x037F, 1, 1, 116),
        (0x0386, 1, 1, 38),
        (0x0388, 3, 1, 37),
        (0x038C, 1, 1, 64),
        (0x038E, 2, 1, 63),
        (0x0391, 17, 1, 32),
        (0x03A3, 9, 1, 32),
        (0x03C2, 1, 1, 1),
        (0x03CF, 1, 1, 8),
        (0x03D0, 1, 1, -30),
        (0x03D1, 1, 1, -25),
        (0x03D5, 1, 1, -15),
        (0x03D6, 1, 1, -22),
        (0x03D8, 12, 2, 1),
        (0x03F0, 1, 1, -54),
        (0x03F1, 1, 1, -48),
        (0x03F4, 1, 1, -60),
        (0x03F5, 1, 1, -64),
        (0x03F7, 1, 1, 1),
        (0x03F9, 1, 1, -7),
        (0x03FA, 1, 1, 1),
        (0x03FD, 3, 1, -130),
        (0x0400, 16, 1, 80),
        (0x0410, 32, 1, 32),
        (0x0460, 17, 2, 1),
        (0x048A, 27, 2, 1),
        (0x04C0, 1, 1, 15),
        (0x04C1, 7, 2, 1),
        (0x04D0, 48, 2, 1),
        (0x0531, 38, 1, 48),
        (0x10A0, 38, 1, 7264),
        (0x10C7, 1, 1, 7264),
        (0x10CD, 1, 1, 7264),
        (0x13F8, 6, 1, -8),
        (0x1C80, 1, 1, -6222),
        (0x1C81, 1, 1, -6221),
        (0x1C82, 1, 1, -6212),
        (0x1C83, 2, 1, -6210),
        (0x1C85, 1, 1, -6211),
        (0x1C86, 1, 1, -6204),
        (0x1C87, 1, 1, -6180),
        (0x1C88, 1, 1, 35267),
        (0x1C89, 1, 1, 1),
        (0x1C90, 43, 1, -3008),
        (0x1CBD, 3, 1, -3008),
        (0x1E00, 75, 2, 1),
        (0x1E9B, 1, 1, -58),
        (0x1EA0, 48, 2, 1),
        (0x1F08, 8, 1, -8),
        (0x1F18, 6, 1, -8),
        (0x1F28, 8, 1, -8),
        (0x1F38, 8, 1, -8),
        (0x1F48, 6, 1, -8),
        (0x1F59, 4, 2, -8),
        (0x1F68, 8, 1, -8),
        (0x1FB8, 2, 1, -8),
        (0x1FBA, 2, 1, -74),
        (0x1FBE, 1, 1, -7173),
        (0x1FC8, 4, 1, -86),
        (0x1FD8, 2, 1, -8),
        (0x1FDA, 2, 1, -100),
        (0x1FE8, 2, 1, -8),
        (0x1FEA, 2, 1, -112),
        (0x1FEC, 1, 1, -7),
        (0x1FF8, 2, 1, -128),
        (0x1FFA, 2, 1, -126),
        (0x2126, 1, 1, -7517),
        (0x212A, 1, 1, -8383),
        (0x212B, 1, 1, -8262),
        (0x2132, 1, 1, 28),
        (0x2160, 16, 1, 16),
        (0x2183, 1, 1, 1),
        (0x24B6, 26, 1, 26),
        (0x2C00, 48, 1, 48),
        (0x2C60, 1, 1, 1),
        (0x2C62, 1, 1, -10743),
        (0x2C63, 1, 1, -3814),
        (0x2C64, 1, 1, -10727),
        (0x2C67, 3, 2, 1),
        (0x2C6D, 1, 1, -10780),
        (0x2C6E, 1, 1, -10749),
        (0x2C6F, 1, 1, -10783),
        (0x2C70, 1, 1, -10782),
        (0x2C72, 1, 1, 1),
        (0x2C75, 1, 1, 1),
        (0x2C7E, 2, 1, -10815),
        (0x2C80, 50, 2, 1),
        (0x2CEB, 2, 2, 1),
        (0x2CF2, 1, 1, 1),
        (0xA640, 23, 2, 1),
        (0xA680, 14, 2, 1),
        (0xA722, 7, 2, 1),
        (0xA732, 31, 2, 1),
        (0xA779, 2, 2, 1),
        (0xA77D, 1, 1, -35332),
        (0xA77E, 5, 2, 1),
        (0xA78B, 1, 1, 1),
        (0xA78D, 1, 1, -42280),
        (0xA790, 2, 2, 1),
        (0xA796, 10, 2, 1),
        (0xA7AA, 1, 1, -42308),
        (0xA7AB, 1, 1, -42319),
        (0xA7AC, 1, 1, -42315),
        (0xA7AD, 1, 1, -42305),
        (0xA7AE, 1, 1, -42308),
        (0xA7B0, 1, 1, -42258),
        (0xA7B1, 1, 1, -42282),
        (0xA7B2, 1, 1, -42261),
        (0xA7B3, 1, 1, 928),
        (0xA7B4, 8, 2, 1),
        (0xA7C4, 1, 1, -48),
        (0xA7C5, 1, 1, -42307),
        (0xA7C6, 1, 1, -35384),
        (0xA7C7, 2, 2, 1),
        (0xA7CB, 1, 1, -42343),
        (0xA7CC, 8, 2, 1),
        (0xA7DC, 1, 1, -42561),
        (0xA7F5, 1, 1, 1),
        (0xAB70, 80, 1, -38864),
        (0xFF21, 26, 1, 32),
        (0x10400, 40, 1, 40),
        (0x104B0, 36, 1, 40),
        (0x10570, 11, 1, 39),
        (0x1057C, 15, 1, 39),
        (0x1058C, 7, 1, 39),
        (0x10594, 2, 1, 39),
        (0x10C80, 51, 1, 64),
        (0x10D50, 22, 1, 32),
        (0x118A0, 32, 1, 32),
        (0x16E40, 32, 1, 32),
        (0x16EA0, 25, 1, 27),
        (0x1E900, 34, 1, 34)
    ]

    private static let multiFoldMap: [UInt32: String] = [
        0x00DF: "\u{73}\u{73}",
        0x0130: "\u{69}\u{307}",
        0x0149: "\u{2BC}\u{6E}",
        0x01F0: "\u{6A}\u{30C}",
        0x0390: "\u{3B9}\u{308}\u{301}",
        0x03B0: "\u{3C5}\u{308}\u{301}",
        0x0587: "\u{565}\u{582}",
        0x1E96: "\u{68}\u{331}",
        0x1E97: "\u{74}\u{308}",
        0x1E98: "\u{77}\u{30A}",
        0x1E99: "\u{79}\u{30A}",
        0x1E9A: "\u{61}\u{2BE}",
        0x1E9E: "\u{73}\u{73}",
        0x1F50: "\u{3C5}\u{313}",
        0x1F52: "\u{3C5}\u{313}\u{300}",
        0x1F54: "\u{3C5}\u{313}\u{301}",
        0x1F56: "\u{3C5}\u{313}\u{342}",
        0x1F80: "\u{1F00}\u{3B9}",
        0x1F81: "\u{1F01}\u{3B9}",
        0x1F82: "\u{1F02}\u{3B9}",
        0x1F83: "\u{1F03}\u{3B9}",
        0x1F84: "\u{1F04}\u{3B9}",
        0x1F85: "\u{1F05}\u{3B9}",
        0x1F86: "\u{1F06}\u{3B9}",
        0x1F87: "\u{1F07}\u{3B9}",
        0x1F88: "\u{1F00}\u{3B9}",
        0x1F89: "\u{1F01}\u{3B9}",
        0x1F8A: "\u{1F02}\u{3B9}",
        0x1F8B: "\u{1F03}\u{3B9}",
        0x1F8C: "\u{1F04}\u{3B9}",
        0x1F8D: "\u{1F05}\u{3B9}",
        0x1F8E: "\u{1F06}\u{3B9}",
        0x1F8F: "\u{1F07}\u{3B9}",
        0x1F90: "\u{1F20}\u{3B9}",
        0x1F91: "\u{1F21}\u{3B9}",
        0x1F92: "\u{1F22}\u{3B9}",
        0x1F93: "\u{1F23}\u{3B9}",
        0x1F94: "\u{1F24}\u{3B9}",
        0x1F95: "\u{1F25}\u{3B9}",
        0x1F96: "\u{1F26}\u{3B9}",
        0x1F97: "\u{1F27}\u{3B9}",
        0x1F98: "\u{1F20}\u{3B9}",
        0x1F99: "\u{1F21}\u{3B9}",
        0x1F9A: "\u{1F22}\u{3B9}",
        0x1F9B: "\u{1F23}\u{3B9}",
        0x1F9C: "\u{1F24}\u{3B9}",
        0x1F9D: "\u{1F25}\u{3B9}",
        0x1F9E: "\u{1F26}\u{3B9}",
        0x1F9F: "\u{1F27}\u{3B9}",
        0x1FA0: "\u{1F60}\u{3B9}",
        0x1FA1: "\u{1F61}\u{3B9}",
        0x1FA2: "\u{1F62}\u{3B9}",
        0x1FA3: "\u{1F63}\u{3B9}",
        0x1FA4: "\u{1F64}\u{3B9}",
        0x1FA5: "\u{1F65}\u{3B9}",
        0x1FA6: "\u{1F66}\u{3B9}",
        0x1FA7: "\u{1F67}\u{3B9}",
        0x1FA8: "\u{1F60}\u{3B9}",
        0x1FA9: "\u{1F61}\u{3B9}",
        0x1FAA: "\u{1F62}\u{3B9}",
        0x1FAB: "\u{1F63}\u{3B9}",
        0x1FAC: "\u{1F64}\u{3B9}",
        0x1FAD: "\u{1F65}\u{3B9}",
        0x1FAE: "\u{1F66}\u{3B9}",
        0x1FAF: "\u{1F67}\u{3B9}",
        0x1FB2: "\u{1F70}\u{3B9}",
        0x1FB3: "\u{3B1}\u{3B9}",
        0x1FB4: "\u{3AC}\u{3B9}",
        0x1FB6: "\u{3B1}\u{342}",
        0x1FB7: "\u{3B1}\u{342}\u{3B9}",
        0x1FBC: "\u{3B1}\u{3B9}",
        0x1FC2: "\u{1F74}\u{3B9}",
        0x1FC3: "\u{3B7}\u{3B9}",
        0x1FC4: "\u{3AE}\u{3B9}",
        0x1FC6: "\u{3B7}\u{342}",
        0x1FC7: "\u{3B7}\u{342}\u{3B9}",
        0x1FCC: "\u{3B7}\u{3B9}",
        0x1FD2: "\u{3B9}\u{308}\u{300}",
        0x1FD3: "\u{3B9}\u{308}\u{301}",
        0x1FD6: "\u{3B9}\u{342}",
        0x1FD7: "\u{3B9}\u{308}\u{342}",
        0x1FE2: "\u{3C5}\u{308}\u{300}",
        0x1FE3: "\u{3C5}\u{308}\u{301}",
        0x1FE4: "\u{3C1}\u{313}",
        0x1FE6: "\u{3C5}\u{342}",
        0x1FE7: "\u{3C5}\u{308}\u{342}",
        0x1FF2: "\u{1F7C}\u{3B9}",
        0x1FF3: "\u{3C9}\u{3B9}",
        0x1FF4: "\u{3CE}\u{3B9}",
        0x1FF6: "\u{3C9}\u{342}",
        0x1FF7: "\u{3C9}\u{342}\u{3B9}",
        0x1FFC: "\u{3C9}\u{3B9}",
        0xFB00: "\u{66}\u{66}",
        0xFB01: "\u{66}\u{69}",
        0xFB02: "\u{66}\u{6C}",
        0xFB03: "\u{66}\u{66}\u{69}",
        0xFB04: "\u{66}\u{66}\u{6C}",
        0xFB05: "\u{73}\u{74}",
        0xFB06: "\u{73}\u{74}",
        0xFB13: "\u{574}\u{576}",
        0xFB14: "\u{574}\u{565}",
        0xFB15: "\u{574}\u{56B}",
        0xFB16: "\u{57E}\u{576}",
        0xFB17: "\u{574}\u{56D}"
    ]

    private static let foldTable: [UInt32: String] = {
        var map = multiFoldMap
        map.reserveCapacity(1600)
        for (start, count, step, delta) in singleFoldRanges {
            for offset in 0..<count {
                let cp = start + UInt32(offset * step)
                let target = UInt32(Int32(cp) + delta)
                if let scalar = Unicode.Scalar(target) {
                    map[cp] = String(scalar)
                }
            }
        }
        return map
    }()

    static func caseFold(_ text: String) -> String {
        let bytes = Array(text.utf8)
        if bytes.allSatisfy({ $0 < 0x80 }) {
            var changed = false
            var out = bytes
            for i in out.indices {
                let b = out[i]
                if b >= 0x41 && b <= 0x5A {
                    out[i] = b + 32
                    changed = true
                }
            }
            return changed ? String(decoding: out, as: UTF8.self) : text
        }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.value < 0x80 {
                let b = UInt8(scalar.value)
                scalars.append(b >= 0x41 && b <= 0x5A ? Unicode.Scalar(b + 32) : scalar)
            } else if let folded = foldTable[scalar.value] {
                scalars.append(contentsOf: folded.unicodeScalars)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Normalizes a CommonMark link or footnote reference label:
    /// trims whitespace, collapses internal whitespace runs to a single space, and performs Unicode case fold.
    /// Returns `nil` when the normalized label is empty.
    static func normalizeReferenceLabel(_ text: String) -> String? {
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var inSpace = false
        var sawContent = false
        for b in bytes {
            if isASCIIWhitespace(b) {
                if sawContent {
                    inSpace = true
                }
            } else {
                if inSpace {
                    out.append(0x20)
                    inSpace = false
                }
                if b == 0 {
                    out.append(contentsOf: [0xEF, 0xBF, 0xBD])
                } else {
                    out.append(b)
                }
                sawContent = true
            }
        }
        guard !out.isEmpty else { return nil }
        return caseFold(String(decoding: out, as: UTF8.self))
    }
}
