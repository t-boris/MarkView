import Foundation

/// How loud a recording is, to tell "the microphone delivered silence" (muted, wrong input device)
/// from "the recognizer heard nothing in real speech". Pure and Foundation-only, so it is testable on
/// its own.
public enum RecordingLevel {
    /// A recording whose loudest sample stays under this fraction of full scale (about -54 dBFS) is
    /// silence: speech through a microphone, even a quiet one, peaks far above it.
    public static let silentPeak: Float = 0.002

    /// The loudest sample of a 16-bit PCM WAV as a fraction of full scale (0...1); nil when `data`
    /// is not such a WAV or holds no samples.
    public static func peak(ofWAV data: Data) -> Float? {
        data.withUnsafeBytes { raw -> Float? in
            pcm16Samples(in: raw).map { loudestSample(raw, at: $0) }
        }
    }

    /// Byte offsets of the samples in the `data` chunk of a 16-bit PCM WAV; nil when `raw` is not one or holds none.
    private static func pcm16Samples(in raw: UnsafeRawBufferPointer) -> StrideTo<Int>? {
        let count = raw.count
        guard count >= 12, text(raw, 0) == "RIFF", text(raw, 8) == "WAVE" else { return nil }
        var offset = 12
        var isPCM16 = false
        while offset + 8 <= count {
            let id = text(raw, offset)
            let size = u32(raw, offset + 4)
            let body = offset + 8
            if id == "fmt ", body + 16 <= count {
                isPCM16 = u16(raw, body) == 1 && u16(raw, body + 14) == 16
            } else if id == "data" {
                return isPCM16 ? sampleOffsets(body: body, declaredSize: size, count: count) : nil
            }
            offset = body + size + (size & 1) // chunks are padded to an even length
        }
        return nil
    }

    private static func sampleOffsets(body: Int, declaredSize: Int, count: Int) -> StrideTo<Int>? {
        // A recorder that was not finalized leaves the size 0 or too large: take what is there.
        let available = count - body
        let length = (declaredSize == 0 || declaredSize > available) ? available : declaredSize
        let samples = length / 2
        guard samples > 0 else { return nil }
        return stride(from: body, to: body + samples * 2, by: 2)
    }

    private static func loudestSample(_ raw: UnsafeRawBufferPointer, at offsets: StrideTo<Int>) -> Float {
        var loudest = 0
        for offset in offsets {
            let value = Int(raw.loadUnaligned(fromByteOffset: offset, as: Int16.self).littleEndian)
            loudest = max(loudest, value == Int(Int16.min) ? 32768 : abs(value))
        }
        return Float(loudest) / 32768
    }

    /// A four-character chunk tag.
    private static func text(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> String {
        String(decoding: raw[offset..<(offset + 4)], as: UTF8.self)
    }

    private static func u16(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> Int {
        Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian)
    }

    private static func u32(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> Int {
        Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian)
    }

    /// The peak in decibels relative to full scale, rounded; -120 for digital silence.
    public static func decibels(_ peak: Float) -> Int {
        peak <= 0 ? -120 : Int((20 * log10(peak)).rounded())
    }

    /// Whether a recording with this peak holds no speech at all.
    public static func isSilent(_ peak: Float) -> Bool { peak < silentPeak }
}
