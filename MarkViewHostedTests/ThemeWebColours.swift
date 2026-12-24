import XCTest
@testable import MarkView

/// Colour arithmetic over [red, green, blue, alpha].
extension ThemeWebSuite {
    /// "rgb(30, 30, 30)" / "rgba(30, 30, 30, 0.5)" → [30, 30, 30, alpha]
    func parseRGB(_ text: String) -> [Double]? {
        guard let open = text.firstIndex(of: "("), let close = text.firstIndex(of: ")") else { return nil }
        let parts = text[text.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return [parts[0], parts[1], parts[2], parts.count > 3 ? parts[3] : 1]
    }
    func hexOf(_ rgb: [Double]) -> String { String(format: "#%02x%02x%02x", Int(rgb[0].rounded()), Int(rgb[1].rounded()), Int(rgb[2].rounded())) }
    func rgbFromHex(_ hex: String) -> [Double] {
        let n = Int(hex.dropFirst(), radix: 16) ?? 0
        return [Double((n >> 16) & 255), Double((n >> 8) & 255), Double(n & 255), 1]
    }
    func luminance(_ c: [Double]) -> Double {
        let l = c.prefix(3).map { v -> Double in let s = v / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    /// `top` painted over `bottom` (alpha of `top` respected).
    func over(_ top: [Double], _ bottom: [Double]) -> [Double] {
        let a = top[3]
        return [top[0] * a + bottom[0] * (1 - a), top[1] * a + bottom[1] * (1 - a), top[2] * a + bottom[2] * (1 - a), 1]
    }
}
