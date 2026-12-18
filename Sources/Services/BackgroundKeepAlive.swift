import Foundation
import AVFoundation

/// Hält die App auch bei gesperrtem Bildschirm oder im Hintergrund aktiv,
/// indem eine unhörbare, endlose Stille-Audiospur im `.mixWithOthers`-Modus abgespielt wird.
/// Überwacht zusätzlich Audio-Unterbrechungen (Anrufe, Siri, Wecker, Media-Reset) und startet sauber neu.
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()
    private var audioPlayer: AVAudioPlayer?
    private var isRunning = false
    private var observersRegistered = false

    private init() {}

    func start() {
        registerObserversIfNeeded()
        guard !isRunning else {
            ensurePlaying()
            return
        }
        isRunning = true
        configureAndPlay()
    }

    func ensurePlaying() {
        guard isRunning else { return }
        if let player = audioPlayer {
            if !player.isPlaying {
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    player.play()
                } catch {
                    configureAndPlay()
                }
            }
        } else {
            configureAndPlay()
        }
    }

    private func registerObserversIfNeeded() {
        guard !observersRegistered else { return }
        observersRegistered = true

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        if type == .ended {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.ensurePlaying()
            }
        }
    }

    @objc private func handleMediaReset(_ notification: Notification) {
        audioPlayer = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.configureAndPlay()
        }
    }

    private func configureAndPlay() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let silentWav = generateSilentWavData()
            let player = try AVAudioPlayer(data: silentWav)
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            print("[BackgroundKeepAlive] Lautlose Audio-Session aktiv")
        } catch {
            print("[BackgroundKeepAlive] Fehler beim Starten: \(error)")
        }
    }

    /// Generiert einen 1-sekündigen PCM-WAV-Header mit Nullen im Speicher
    private func generateSilentWavData() -> Data {
        var data = Data()
        let sampleRate: Int32 = 44100
        let channels: Int16 = 1
        let bitsPerSample: Int16 = 16
        let numSamples: Int32 = sampleRate
        let subChunk2Size = numSamples * Int32(channels) * Int32(bitsPerSample / 8)
        let chunkSize = 36 + subChunk2Size

        data.append("RIFF".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        let subChunk1Size: Int32 = 16
        data.append(withUnsafeBytes(of: subChunk1Size.littleEndian) { Data($0) })
        let audioFormat: Int16 = 1
        data.append(withUnsafeBytes(of: audioFormat.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        let byteRate = sampleRate * Int32(channels) * Int32(bitsPerSample / 8)
        data.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        let blockAlign = channels * (bitsPerSample / 8)
        data.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })
        data.append("data".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: subChunk2Size.littleEndian) { Data($0) })
        data.append(Data(count: Int(subChunk2Size)))

        return data
    }
}
