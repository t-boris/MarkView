import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import MarkView

extension QAVideoChecks {
    func checkAppendDoesNotBlock() async throws {
        let size = CGSize(width: 1280, height: 720)
        let writer = try QAVideoWriter(url: tempURL("big.mp4"), pictureSize: size)
        let pictures = [picture(2000, 1200, top: red, bottom: blue), picture(2000, 1200, top: green, bottom: red)]
        var slowest = 0.0
        for step in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            try writer.append(pictures[step % 2], at: Double(step) * 0.5, subtitle: "Step \(step): " + String(repeating: "the quick brown fox ", count: 4))
            slowest = max(slowest, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
        }
        check("no append took 100 ms (slowest \(Int(slowest * 1000)) ms)", slowest < 0.1)
        let url = try await writer.finish()
        let video = try await readVideo(url, keep: [])
        check("a 1280 x 720 video is 1280 x 784, with a frame for every tenth of a second up to 14.5 s and one more", video.size == CGSize(width: 1280, height: 784) && video.times.count == 146)
        check("its duration is the last time plus one frame", abs(video.duration - 14.6) < 0.3)
    }

    func checkErrors() async throws {
        let url = tempURL("errors.mp4")
        check("a zero-size picture is refused", raises({ _ = try QAVideoWriter(url: url, pictureSize: .zero) }, { $0 == .zeroSizePicture }))
        check("a picture with no height is refused", raises({ _ = try QAVideoWriter(url: url, pictureSize: CGSize(width: 100, height: 0)) }, { $0 == .zeroSizePicture }))
        check("a picture with a negative width is refused", raises({ _ = try QAVideoWriter(url: url, pictureSize: CGSize(width: -5, height: 100)) }, { $0 == .zeroSizePicture }))
        check("a negative band height is refused", raises({ _ = try QAVideoWriter(url: url, pictureSize: size320, bandHeight: -1) }, { if case .invalidSettings = $0 { return true }; return false }))
        check("a frame rate of zero is refused", raises({ _ = try QAVideoWriter(url: url, pictureSize: size320, framesPerSecond: 0) }, { if case .invalidSettings = $0 { return true }; return false }))
        check("an unwritable location is refused", raises({ _ = try QAVideoWriter(url: URL(fileURLWithPath: "/System/qa-video-checks/out.mp4"), pictureSize: size320) },
                                                           { if case .unwritableDestination = $0 { return true }; return false }))
        check("an address that is not a file is refused", raises({ _ = try QAVideoWriter(url: URL(string: "https://example.com/out.mp4")!, pictureSize: size320) },
                                                                  { if case .unwritableDestination = $0 { return true }; return false }))
        check("a refused writer leaves no file", !FileManager.default.fileExists(atPath: url.path))
        try await checkRefusedFrames(url: url)
        try await checkEmptyVideoAndMessages()
    }

    func checkRefusedFrames(url: URL) async throws {
        let writer = try QAVideoWriter(url: url, pictureSize: size320)
        let red320 = picture(320, 180, top: red)
        try writer.append(red320, at: 2.0, subtitle: "Two seconds in")
        check("a time before the previous one is refused", raises({ try writer.append(red320, at: 1.0, subtitle: nil) }, { $0 == .timeWentBackwards(previous: 2.0, requested: 1.0) }))
        check("a time that is not a number is refused", raises({ try writer.append(red320, at: .nan, subtitle: nil) }, { if case .invalidTime = $0 { return true }; return false }))
        check("a negative time is refused", raises({ try writer.append(red320, at: -1, subtitle: nil) }, { if case .invalidTime = $0 { return true }; return false }))
        try writer.append(red320, at: 2.0, subtitle: "Same time is fine")
        try writer.append(red320, at: 3.0, subtitle: nil)
        let finished = try await writer.finish()
        check("the writer is still usable after a refused frame", finished == url && FileManager.default.fileExists(atPath: url.path))
        let video = try await readVideo(url, keep: [])
        check("the refused frames left no trace: the video ends one frame after 3.0 s", video.times.count == 31 && abs(video.duration - 3.1) < 0.3)
        check("appending after finish is refused", raises({ try writer.append(red320, at: 4.0, subtitle: nil) }, { $0 == .alreadyFinished }))
        check("finishing twice is refused", await raisesAsync({ _ = try await writer.finish() }, { $0 == .alreadyFinished }))
    }

    func checkEmptyVideoAndMessages() async throws {
        let empty = try QAVideoWriter(url: tempURL("empty.mp4"), pictureSize: size320)
        check("finishing without a picture is refused", await raisesAsync({ _ = try await empty.finish() }, { $0 == .noFrames }))
        check("and leaves no file", !FileManager.default.fileExists(atPath: tempURL("empty.mp4").path))

        let allDescribed: [QAVideoError] = [.unwritableDestination(path: "/x", reason: "r"), .zeroSizePicture, .invalidSettings("s"), .invalidTime(-1),
                                            .timeWentBackwards(previous: 2, requested: 1), .alreadyFinished, .noFrames, .pixelBufferUnavailable, .writerFailed("w")]
        check("every error has a message", allDescribed.allSatisfy { !($0.errorDescription ?? "").isEmpty })
    }

    func checkDestination() async throws {
        let nested = tempURL("a/b/c/nested.mp4")
        let (_, nestedVideo) = try await write("a/b/c/nested.mp4", .init(size: size320), steps: [Step(picture: picture(320, 180, top: red), time: 0, subtitle: nil)], keep: [])
        check("missing folders are created", FileManager.default.fileExists(atPath: nested.path) && nestedVideo.playable)

        try Data("not a video".utf8).write(to: tempURL("replace.mp4"))
        let (_, replaced) = try await write("replace.mp4", .init(size: size320), steps: [Step(picture: picture(320, 180, top: green), time: 0, subtitle: nil)], keep: [])
        check("an existing file is replaced", replaced.playable && replaced.times.count == 1)

        var dropped: QAVideoWriter? = try QAVideoWriter(url: tempURL("dropped.mp4"), pictureSize: size320)
        try dropped?.append(picture(320, 180, top: red), at: 0, subtitle: "Never finished")
        dropped = nil
        var gone = false
        for _ in 0..<100 where !gone {
            gone = !FileManager.default.fileExists(atPath: tempURL("dropped.mp4").path)
            if !gone { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        check("a writer dropped without finish leaves no half-written file", gone)
    }
}
