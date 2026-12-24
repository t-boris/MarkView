import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import MarkView

extension QAVideoChecks {
    /// Decodes the file at `url`; keeps the pixels of the frames listed in `keep` (all of them when nil).
    func readVideo(_ url: URL, keep: [Int]? = nil) async throws -> Video {
        let asset = AVURLAsset(url: url)
        var video = Video()
        video.playable = try await asset.load(.isPlayable)
        video.duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        video.videoTracks = tracks.count
        guard let track = tracks.first else { return video }
        video.size = try await track.load(.naturalSize)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "qa-video-checks", code: 1) }
        var index = 0
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            video.times.append(time)
            if keep == nil || keep!.contains(index), let buffer = CMSampleBufferGetImageBuffer(sample) {
                video.frames[index] = copyFrame(buffer, time: time)
            }
            index += 1
        }
        return video
    }

    /// The pixels of one decoded buffer, without the padding at the end of its rows.
    func copyFrame(_ buffer: CVImageBuffer, time: Double) -> Frame {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            bytes.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: row * width * 4).update(from: base.advanced(by: row * rowBytes), count: width * 4) }
        }
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        return Frame(time: time, width: width, height: height, bytes: bytes)
    }

    // MARK: - Measuring pixels

    func count(_ frame: Frame, _ region: Region, where predicate: (RGB) -> Bool) -> Int {
        var n = 0
        for y in region.y0..<region.y1 { for x in region.x0..<region.x1 where predicate(frame.pixel(x, y)) { n += 1 } }
        return n
    }

    func fraction(_ frame: Frame, _ region: Region, where predicate: (RGB) -> Bool) -> Double {
        Double(count(frame, region, where: predicate)) / Double(max(1, region.width * region.height))
    }

    func near(_ color: RGB, tolerance: Int = 16) -> (RGB) -> Bool {
        { abs($0.r - color.r) <= tolerance && abs($0.g - color.g) <= tolerance && abs($0.b - color.b) <= tolerance }
    }

    func luma(_ p: RGB) -> Int { (p.r * 299 + p.g * 587 + p.b * 114) / 1000 }
    func isDark(_ p: RGB) -> Bool { max(p.r, p.g, p.b) <= 60 }
    func isBlack(_ p: RGB) -> Bool { max(p.r, p.g, p.b) <= 24 }
    func isLight(_ p: RGB) -> Bool { luma(p) >= 170 }
    func isNearWhite(_ p: RGB) -> Bool { min(p.r, p.g, p.b) >= 200 }

    func pictureMatches(_ frame: Frame, _ layout: Layout, _ color: RGB) -> Bool {
        fraction(frame, layout.pictureInside, where: near(color)) >= 0.99
    }

    func bandIsDark(_ frame: Frame, _ layout: Layout) -> Bool { count(frame, layout.band, where: { !isDark($0) }) == 0 }

    /// The rows (relative to the band) that hold light text pixels: first and last, or nil when the band has no text.
    func textRows(_ frame: Frame, _ layout: Layout) -> (first: Int, last: Int)? {
        var first: Int?, last: Int?
        for y in layout.band.y0..<layout.band.y1 where count(frame, Region(x0: 0, y0: y, x1: layout.width, y1: y + 1), where: isLight) > 0 {
            if first == nil { first = y - layout.band.y0 }
            last = y - layout.band.y0
        }
        if let first, let last { return (first, last) }
        return nil
    }
}
