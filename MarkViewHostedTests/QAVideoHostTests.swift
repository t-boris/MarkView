import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testQAVideoEncodingAndGeometry() async throws {
        try await QAVideoChecks().run()
    }
}

final class QAVideoChecks {
    func check(_ message: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    struct RGB { let r: Int, g: Int, b: Int }

    let red = RGB(r: 200, g: 40, b: 40)
    let green = RGB(r: 40, g: 160, b: 60)
    let blue = RGB(r: 40, g: 80, b: 200)
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    func cgColor(_ c: RGB) -> CGColor { CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1) }

    /// A picture of one colour, or with `top` on its upper half and `bottom` on its lower half.
    func picture(_ width: Int, _ height: Int, top: RGB, bottom: RGB? = nil) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(cgColor(bottom ?? top))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(cgColor(top))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))   // the context origin is bottom left
        return context.makeImage()!
    }

    struct Frame {
        let time: Double
        let width: Int
        let height: Int
        let bytes: [UInt8]   // BGRA, tightly packed, first row = top of the picture

        func pixel(_ x: Int, _ y: Int) -> RGB {
            let i = (y * width + x) * 4
            return RGB(r: Int(bytes[i + 2]), g: Int(bytes[i + 1]), b: Int(bytes[i]))
        }
    }

    /// A rectangle of pixels; `x1` and `y1` are exclusive. Rows count from the top of the video.
    struct Region {
        let x0: Int, y0: Int, x1: Int, y1: Int
        var width: Int { x1 - x0 }
        var height: Int { y1 - y0 }
    }

    struct Video {
        var playable = false
        var videoTracks = 0
        var size = CGSize.zero
        var duration = 0.0
        var times: [Double] = []          // presentation time of every frame, in order
        var frames: [Int: Frame] = [:]    // the frames asked for, by index
    }

    /// The layout of a test video: the picture area on top (`pictureHeight` rows), the band under it.
    struct Layout {
        let width: Int, pictureHeight: Int, height: Int
        var picture: Region { Region(x0: 0, y0: 0, x1: width, y1: pictureHeight) }
        /// The picture area without a margin where the encoder blurs the edge against the black or the band.
        var pictureInside: Region { Region(x0: 4, y0: 4, x1: width - 4, y1: pictureHeight - 4) }
        var band: Region { Region(x0: 0, y0: pictureHeight, x1: width, y1: height) }
    }

    struct Step {
        let picture: CGImage
        let time: Double
        let subtitle: String?
    }

    /// How a test video is written: the picture size, the subtitle band and the frame rate.
    struct VideoSettings {
        let size: CGSize
        var band: CGFloat = 64
        var fps: Int = 10
    }

    let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qa-video-checks-\(UUID().uuidString)")

    func tempURL(_ name: String) -> URL { temp.appendingPathComponent(name) }

    let basic = Layout(width: 320, pictureHeight: 180, height: 244)
    let size320 = CGSize(width: 320, height: 180)

    let longLatin = String(repeating: "Verify that the order confirmation page shows the total price. ", count: 80)
    let longCyrillic = String(repeating: "Проверьте, что на странице подтверждения заказа показана итоговая сумма. ", count: 45)
    let unbroken = "https://example.com/" + String(repeating: "a", count: 700)
    let japanese = String(repeating: "日本語のテキストは長い文章でも折り返されます。", count: 40) + " 🙂🙂"
    let lineBreaks = "Line one\nLine two\n\nLine three\n   Line four"
    let long = Layout(width: 640, pictureHeight: 360, height: 424)

    func run() async throws {
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        await section("a run with a gap, no subtitle and a Cyrillic subtitle", checkRunWithGap)
        await section("a picture of another shape is fitted on black, not stretched or flipped", checkOtherShapes)
        await section("odd sizes are rounded up to even", checkOddSizes)
        await section("a picture after time zero is preceded by black", checkLeadIn)
        await section("two pictures at the same time: the later one wins", checkSameTime)
        await section("a frame rate other than ten", checkOtherFrameRate)
        await section("very long and unusual subtitles", checkLongSubtitles)
        await section("how a subtitle is laid out", checkSubtitleLayout)
        await section("appending does not block the caller", checkAppendDoesNotBlock)
        await section("errors", checkErrors)
        await section("the destination", checkDestination)
        await section("input markers in the exported video", checkInputMarkers)

        try? FileManager.default.removeItem(at: temp)
    }

    /// Writes the steps to `name` and returns the writer and the decoded video.
    func write(_ name: String, _ settings: VideoSettings, steps: [Step], keep: [Int]? = nil) async throws -> (QAVideoWriter, Video) {
        let writer = try QAVideoWriter(url: tempURL(name), pictureSize: settings.size, bandHeight: settings.band, framesPerSecond: settings.fps)
        for step in steps { try writer.append(step.picture, at: step.time, subtitle: step.subtitle) }
        let url = try await writer.finish()
        return (writer, try await readVideo(url, keep: keep))
    }

    func raises(_ body: () throws -> Void, _ matches: (QAVideoError) -> Bool) -> Bool {
        do { try body() } catch let error as QAVideoError { return matches(error) } catch { return false }
        return false
    }

    func raisesAsync(_ body: () async throws -> Void, _ matches: (QAVideoError) -> Bool) async -> Bool {
        do { try await body() } catch let error as QAVideoError { return matches(error) } catch { return false }
        return false
    }

    func section(_ name: String, _ body: () async throws -> Void) async {
        print("-- \(name)")
        do { try await body() } catch { check("\(name) ends without an unexpected error (\(error))", false) }
    }
}
