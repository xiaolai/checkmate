import Foundation

/// Minimal 16-bit signed linear PCM and RIFF/WAVE helpers (24 kHz mono default).
public enum PCM {
    public static let sampleRate: Int = 24_000

    /// Encodes normalized [-1, 1] floating-point samples as little-endian Int16 PCM bytes.
    /// Non-finite samples map to 0.
    public static func encode(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let value: Int16
            if !sample.isFinite {
                value = 0
            } else {
                let clamped = max(-1.0 as Float, min(1.0 as Float, sample))
                let scaled = clamped < 0 ? clamped * 32768.0 : clamped * 32767.0
                value = Int16(clamping: Int(scaled.rounded()))
            }
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// Decodes little-endian Int16 PCM bytes into normalized [-1, 1] floats.
    /// Trailing odd bytes are ignored; empty or 1-byte buffers return `[]`.
    public static func decode(_ data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        var output = [Float]()
        output.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let lo = UInt16(raw[i * 2])
                let hi = UInt16(raw[i * 2 + 1])
                let signed = Int16(bitPattern: lo | (hi << 8))
                let normalized = signed < 0 ? Float(signed) / 32768.0 : Float(signed) / 32767.0
                output.append(normalized)
            }
        }
        return output
    }

    /// Wraps raw PCM bytes with a standard 44-byte RIFF/WAVE PCM header.
    public static func wav(_ pcm: Data, sampleRate: Int = sampleRate, channels: Int = 1, bitsPerSample: Int = 16) -> Data {
        let rate = UInt32(max(1, sampleRate))
        let ch = UInt16(max(1, channels))
        let bits = UInt16(max(8, bitsPerSample))
        let dataSize = UInt32(clamping: pcm.count)
        let byteRate = rate &* UInt32(ch) &* UInt32(bits / 8)
        let blockAlign = ch &* (bits / 8)
        var out = Data(capacity: 44 + pcm.count)
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        out.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36) &+ dataSize)
        out.append(contentsOf: "WAVE".utf8)
        out.append(contentsOf: "fmt ".utf8) // not localized: RIFF chunk identifier
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(ch)
        appendLE(rate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bits)
        out.append(contentsOf: "data".utf8)
        appendLE(dataSize)
        out.append(pcm)
        return out
    }

    /// Extracts raw PCM16 payload and sample rate from a RIFF/WAVE container.
    public static func parseWAV(_ data: Data) -> (pcm: Data, sampleRate: Int, channels: Int, bitsPerSample: Int)? {
        guard data.count >= 44 else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46, // RIFF
              bytes[8] == 0x57, bytes[9] == 0x41, bytes[10] == 0x56, bytes[11] == 0x45 // WAVE
        else { return nil }
        func u16(_ o: Int) -> UInt16 { UInt16(bytes[o]) | (UInt16(bytes[o + 1]) << 8) }
        func u32(_ o: Int) -> UInt32 {
            UInt32(bytes[o]) | (UInt32(bytes[o + 1]) << 8) | (UInt32(bytes[o + 2]) << 16) | (UInt32(bytes[o + 3]) << 24)
        }
        var hasFmt = false
        var audioFormat: UInt16 = 0
        var channels: UInt16 = 0
        var rate: UInt32 = 0
        var bits: UInt16 = 0
        var pcm: Data?
        var pos = 12
        while pos + 8 <= bytes.count {
            let chunkID = String(bytes: bytes[pos..<(pos + 4)], encoding: .ascii) ?? ""
            let chunkSize = Int(u32(pos + 4))
            let start = pos + 8
            guard chunkSize >= 0, start <= bytes.count else { break }
            let end = min(bytes.count, start + chunkSize)
            if chunkID == "fmt ", end - start >= 16 { // not localized: RIFF chunk identifier
                hasFmt = true
                audioFormat = u16(start)
                channels = u16(start + 2)
                rate = u32(start + 4)
                bits = u16(start + 14)
            } else if chunkID == "data" {
                pcm = Data(bytes[start..<end])
            }
            if hasFmt, pcm != nil { break }
            let step = chunkSize + (chunkSize & 1)
            let next = start + step
            if next <= pos || next > bytes.count { break }
            pos = next
        }
        guard hasFmt, audioFormat == 1, channels >= 1, rate > 0, bits == 16, let payload = pcm else { return nil }
        return (payload, Int(rate), Int(channels), Int(bits))
    }

    /// Validates that `data` is a well-formed 24 kHz mono 16-bit PCM RIFF/WAVE file with non-empty audio.
    public static func isValidWAV(_ data: Data) -> Bool {
        guard let parsed = parseWAV(data) else { return false }
        return parsed.channels == 1
            && parsed.sampleRate == sampleRate
            && parsed.bitsPerSample == 16
            && !parsed.pcm.isEmpty
            && parsed.pcm.count.isMultiple(of: 2)
    }

    /// Resamples mono PCM16 linearly to target sample rate when a provider returns a non-24 kHz WAV.
    public static func resampleMono(_ pcm: Data, from sourceRate: Int, to targetRate: Int = sampleRate) -> Data {
        guard sourceRate > 0, targetRate > 0, sourceRate != targetRate else { return pcm }
        let samples = decode(pcm)
        guard samples.count > 1 else { return pcm }
        let ratio = Double(sourceRate) / Double(targetRate)
        let outCount = max(1, Int((Double(samples.count) / ratio).rounded()))
        var out = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = min(samples.count - 1, Int(pos))
            let next = min(samples.count - 1, idx + 1)
            let frac = Float(pos - Double(idx))
            out[i] = samples[idx] * (1 - frac) + samples[next] * frac
        }
        return encode(out)
    }

    /// Computes normalized RMS amplitude in [0, 1] for mono PCM16 data.
    public static func rms(_ pcm: Data) -> Double {
        let samples = decode(pcm)
        guard !samples.isEmpty else { return 0 }
        var sumSq = 0.0
        for s in samples {
            let d = Double(s)
            sumSq += d * d
        }
        return sqrt(sumSq / Double(samples.count))
    }

    /// Plausibility check for synthesized narration clips: non-empty even PCM16, audible energy,
    /// and duration at least `letters / 25` seconds (minimum 0.1s).
    public static func isPlausible(pcm: Data, text: String, sampleRate: Int = sampleRate) -> Bool {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2), sampleRate > 0 else { return false }
        let samples = pcm.count / 2
        let seconds = Double(samples) / Double(sampleRate)
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let minimumSeconds = max(0.1, Double(letters) / 25.0)
        guard seconds >= minimumSeconds else { return false }
        return rms(pcm) >= 0.002
    }
}

/// Tracks a single spoken coach turn across generation and audio playback so a turn finishes only once both complete.
public struct VoiceTurnGate: Equatable, Sendable {
    public private(set) var generatingResponse = false
    private var expectingPlayback = false
    private var playing = false
    private var playbackFinished = false

    public init() {}

    public var ready: Bool { !generatingResponse && !expectingPlayback && !playing }

    public mutating func begin() {
        generatingResponse = true
        expectingPlayback = false
        playing = false
        playbackFinished = false
    }

    public mutating func playbackStarted() {
        playing = true
        playbackFinished = false
    }

    public mutating func playbackEnded() {
        playing = false
        expectingPlayback = false
        playbackFinished = true
    }

    public mutating func generated(hasAudio: Bool) {
        generatingResponse = false
        if hasAudio && !playbackFinished {
            expectingPlayback = true
        } else {
            expectingPlayback = false
        }
    }

    public mutating func reset() {
        generatingResponse = false
        expectingPlayback = false
        playing = false
        playbackFinished = false
    }
}
