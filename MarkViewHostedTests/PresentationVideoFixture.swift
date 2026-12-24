import AVFoundation
import CoreVideo
import Foundation

/// A real, short H.264 video for the tests of a slide's video: two seconds of frames whose colour changes, written with
/// `AVAssetWriter`, so the player has something to decode and its time something to advance through.
enum PresentationVideoFixture {
    struct Failure: Error {
        let reason: String
    }

    static func write(to url: URL, seconds: Int = 2, framesPerSecond: Int32 = 10) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let width = 160, height = 100
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw Failure(reason: "the writer did not start: \(String(describing: writer.error))") }
        writer.startSession(atSourceTime: .zero)
        let frames = seconds * Int(framesPerSecond)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
            guard let buffer = made else { throw Failure(reason: "no pixel buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                // One colour per frame, from blue to orange: a decoded frame is never black.
                let shade = UInt8(40 + 200 * frame / max(1, frames - 1))
                let pixels = base.bindMemory(to: UInt8.self, capacity: CVPixelBufferGetDataSize(buffer))
                let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
                for row in 0..<height {
                    for column in 0..<width {
                        let at = row * rowBytes + column * 4
                        pixels[at] = 255 - shade
                        pixels[at + 1] = 120
                        pixels[at + 2] = shade
                        pixels[at + 3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: framesPerSecond)) else {
                throw Failure(reason: "a frame was refused: \(String(describing: writer.error))")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure(reason: "the video was not written: \(String(describing: writer.error))") }
    }
}
