import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import MarkView

extension QAVideoChecks {
    func checkRunWithGap() async throws {
        let steps = [
            Step(picture: picture(320, 180, top: red), time: 0, subtitle: "Open the page and click Sign in"),
            Step(picture: picture(320, 180, top: green), time: 2.5, subtitle: nil),
            Step(picture: picture(320, 180, top: blue), time: 4.0, subtitle: "Нажмите «Войти» и проверьте, что появилось приветствие"),
        ]
        let (writer, video) = try await write("run.mp4", .init(size: size320), steps: steps, keep: [5, 24, 25, 39, 40])
        check("the file exists", FileManager.default.fileExists(atPath: tempURL("run.mp4").path))
        check("the file is playable", video.playable)
        check("the file has one video track", video.videoTracks == 1)
        check("the video size is the picture width by the picture height plus the band", video.size == CGSize(width: 320, height: 244))
        check("the duration is the last time plus one frame (4.1 s)", abs(video.duration - 4.1) < 0.3)
        check("the frame count is the duration times the frame rate", abs(video.times.count - Int((video.duration * 10).rounded())) <= 1 && video.times.count == 41)
        check("framesWritten is the number of frames in the file", writer.framesWritten == video.times.count)
        check("the frame rate is constant: every frame is one tenth of a second after the previous one",
              video.times.enumerated().allSatisfy { abs($0.element - Double($0.offset) / 10) < 0.002 })
        checkGapFrames(video)
        checkLaterFrames(video)
    }

    func checkGapFrames(_ video: Video) {
        if let f = video.frames[5] {
            check("a frame inside the first step shows its picture", pictureMatches(f, basic, red))
            check("a frame with a subtitle has light text pixels in the band", count(f, basic.band, where: isLight) > 40)
            check("the text stays inside the band with room above and below", textRows(f, basic).map { $0.first >= 3 && $0.last <= basic.band.height - 4 } ?? false)
            check("no text pixel reaches the picture", count(f, basic.pictureInside, where: isNearWhite) == 0)
        } else { check("frame 5 was decoded", false) }
        if let f = video.frames[24] {
            check("the gap is filled with the previous picture (frame 24, 2.4 s)", pictureMatches(f, basic, red))
            check("the gap is filled with the previous subtitle", count(f, basic.band, where: isLight) > 40)
        } else { check("frame 24 was decoded", false) }
    }

    func checkLaterFrames(_ video: Video) {
        if let f = video.frames[25] {
            check("the next picture starts exactly at its time (frame 25, 2.5 s)", pictureMatches(f, basic, green))
            check("a frame with no subtitle has a uniformly dark band", bandIsDark(f, basic))
        } else { check("frame 25 was decoded", false) }
        if let f = video.frames[39] {
            check("the picture is held until the end of the step", pictureMatches(f, basic, green) && bandIsDark(f, basic))
        } else { check("frame 39 was decoded", false) }
        if let f = video.frames[40] {
            check("the last picture is written for one frame duration", pictureMatches(f, basic, blue))
            check("a Cyrillic subtitle draws in the band", count(f, basic.band, where: isLight) > 60 && !bandIsDark(f, basic))
            check("the Cyrillic text stays inside the band", textRows(f, basic).map { $0.first >= 3 && $0.last <= basic.band.height - 4 } ?? false)
        } else { check("frame 40 was decoded", false) }
    }

    func checkOtherShapes() async throws {
        let tall = picture(160, 180, top: red, bottom: blue)           // 160 x 180 in a 320 x 180 area: bars left and right
        let wide = picture(640, 90, top: green)                        // 640 x 90: scaled to 320 x 45, bars above and below
        let steps = [Step(picture: tall, time: 0, subtitle: nil), Step(picture: wide, time: 1, subtitle: nil)]
        let (_, video) = try await write("shapes.mp4", .init(size: size320), steps: steps, keep: [0, 10])
        if let f = video.frames[0] {
            check("the bars beside a tall picture are black", fraction(f, Region(x0: 4, y0: 4, x1: 70, y1: 176), where: isBlack) >= 0.99
                  && fraction(f, Region(x0: 250, y0: 4, x1: 316, y1: 176), where: isBlack) >= 0.99)
            check("the upper half of the picture is at the top", fraction(f, Region(x0: 100, y0: 10, x1: 220, y1: 80), where: near(red)) >= 0.99)
            check("the lower half of the picture is at the bottom", fraction(f, Region(x0: 100, y0: 100, x1: 220, y1: 170), where: near(blue)) >= 0.99)
        } else { check("frame 0 was decoded", false) }
        if let f = video.frames[10] {
            check("the bars above and below a wide picture are black", fraction(f, Region(x0: 10, y0: 4, x1: 310, y1: 60), where: isBlack) >= 0.99
                  && fraction(f, Region(x0: 10, y0: 120, x1: 310, y1: 176), where: isBlack) >= 0.99)
            check("a wide picture fills the width", fraction(f, Region(x0: 10, y0: 76, x1: 310, y1: 104), where: near(green)) >= 0.99)
        } else { check("frame 10 was decoded", false) }
    }

    func checkOddSizes() async throws {
        let (writer, video) = try await write("odd.mp4", .init(size: CGSize(width: 321, height: 181)), steps: [Step(picture: picture(321, 181, top: red), time: 0, subtitle: "Odd")])
        check("an odd picture width becomes even and the height is the picture plus the band, even", video.size == CGSize(width: 322, height: 246))
        check("the geometry says the same", writer.geometry.width == 322 && writer.geometry.height == 246 && writer.geometry.pictureHeight == 181)
        let exact = QAVideoGeometry(pictureSize: CGSize(width: 1280, height: 720), bandHeight: 64)
        check("even sizes are kept as they are", exact?.width == 1280 && exact?.pictureHeight == 720 && exact?.bandHeight == 64 && exact?.height == 784)
        let fractional = QAVideoGeometry(pictureSize: CGSize(width: 100.2, height: 50.2), bandHeight: 10.5)
        check("fractional sizes are rounded up", fractional?.width == 102 && fractional?.pictureHeight == 51 && fractional?.height == 62)
    }

    func checkLeadIn() async throws {
        let (_, video) = try await write("leadin.mp4", .init(size: size320), steps: [Step(picture: picture(320, 180, top: red), time: 1.0, subtitle: "Late")], keep: [5, 10])
        check("the video covers the time before the first picture", video.times.count == 11 && abs(video.duration - 1.1) < 0.3)
        if let f = video.frames[5] { check("the time before the first picture is black with a dark band", fraction(f, basic.pictureInside, where: isBlack) >= 0.99 && bandIsDark(f, basic)) }
        else { check("frame 5 was decoded", false) }
        if let f = video.frames[10] { check("the first picture shows from its time", pictureMatches(f, basic, red) && count(f, basic.band, where: isLight) > 20) }
        else { check("frame 10 was decoded", false) }
    }

    func checkSameTime() async throws {
        let steps = [Step(picture: picture(320, 180, top: red), time: 0, subtitle: "First"), Step(picture: picture(320, 180, top: green), time: 0, subtitle: nil)]
        let (_, video) = try await write("same.mp4", .init(size: size320), steps: steps, keep: [0])
        check("one frame is written", video.times.count == 1)
        if let f = video.frames[0] { check("it shows the later picture and no subtitle", pictureMatches(f, basic, green) && bandIsDark(f, basic)) }
        else { check("frame 0 was decoded", false) }
    }

    func checkOtherFrameRate() async throws {
        let steps = [Step(picture: picture(320, 180, top: red), time: 0, subtitle: nil), Step(picture: picture(320, 180, top: blue), time: 1.0, subtitle: nil)]
        let (_, video) = try await write("fps25.mp4", .init(size: size320, fps: 25), steps: steps, keep: [24, 25])
        check("25 frames per second: 26 frames for one second plus the last picture", video.times.count == 26)
        check("the frame times are 40 ms apart", video.times.enumerated().allSatisfy { abs($0.element - Double($0.offset) / 25) < 0.002 })
        if let a = video.frames[24], let b = video.frames[25] { check("the switch happens at 1.0 s", pictureMatches(a, basic, red) && pictureMatches(b, basic, blue)) }
        else { check("frames 24 and 25 were decoded", false) }
    }
}
