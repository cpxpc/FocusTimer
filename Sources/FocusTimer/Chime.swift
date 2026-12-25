import AVFoundation
import CoreAudio
import FocusCore

/// The web page's chimes, synthesised the same way.
@MainActor
final class Chime {
    private var players: [Tune: AVAudioPlayer] = [:]
    /// The last alert, in case it went to headphones nobody was wearing.
    private var last: (tune: Tune, at: Date)?

    init() {
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.outputChanged() }
        }
    }

    func play(_ tune: Tune) {
        last = tune == .start ? nil : (tune, Date())
        sound(tune)
    }

    private func sound(_ tune: Tune) {
        let p = players[tune] ?? (try? AVAudioPlayer(data: Self.wav(tune)))
        players[tune] = p
        p?.currentTime = 0
        p?.play()
    }

    /// Playing to AirPods that aren't in use makes macOS move the sound to the speakers a few seconds later, when
    /// the chime is nearly over. So an alert that just played is played once more where the sound goes now.
    func outputChanged(_ now: Date = Date()) {
        guard let l = last, now.timeIntervalSince(l.at) < 5 else { return }
        last = nil
        // The new output takes a moment to start.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.sound(l.tune) }
    }

    private typealias Note = (hz: Double, at: Double, length: Double)

    private static func notes(_ tune: Tune) -> [Note] {
        switch tune {
        case .focus: return [(659, 0, 0.35), (784, 0.18, 0.35), (988, 0.36, 0.6)]
        case .rest: return [(523, 0, 0.5), (392, 0.3, 0.8)]
        case .done: return [(523, 0, 0.3), (659, 0.15, 0.3), (784, 0.3, 0.3), (1047, 0.45, 0.9)]
        case .start: return [(784, 0, 0.18)]
        }
    }

    private static func wav(_ tune: Tune) -> Data {
        let rate = 22050.0, notes = notes(tune), repeats = tune == .start ? 1 : 2
        let length = Double(repeats - 1) * 1.3 + notes.map { $0.at + $0.length }.max()! + 0.1
        var pcm = [Double](repeating: 0, count: Int((length * rate).rounded(.up)))
        for k in 0..<repeats {
            for n in notes {
                let first = Int((Double(k) * 1.3 + n.at) * rate)
                for i in 0..<Int(n.length * rate) where first + i < pcm.count {
                    let t = Double(i) / rate, phase = 2 * Double.pi * n.hz * t
                    let envelope = min(1, t / 0.012) * exp(-4.5 * t / n.length)
                    pcm[first + i] += envelope * (sin(phase) + 0.25 * sin(2 * phase) + 0.1 * sin(3 * phase))
                }
            }
        }
        let gain = 0.9 / (pcm.map(abs).max() ?? 1)
        var out = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        let bytes = UInt32(pcm.count * 2)
        out += Data("RIFF".utf8); put(36 + bytes); out += Data("WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16))
        out += Data("data".utf8); put(bytes)
        for v in pcm { put(Int16(v * gain * 32767)) }
        return out
    }
}
