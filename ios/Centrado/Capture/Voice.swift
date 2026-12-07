import AVFoundation

/// Guía hablada en español para quien sostiene el teléfono sin poder leer la pantalla.
final class Voice {
    static let shared = Voice()
    private let synth = AVSpeechSynthesizer()
    private var lastText = ""
    private var lastTime = Date.distantPast
    private var prepared = false

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func say(_ text: String, force: Bool = false) {
        let now = Date()
        let since = now.timeIntervalSince(lastTime)
        if !force {
            if text == lastText && since < 6 { return }
            if since < 1.8 { return }
        }
        prepare()
        lastText = text
        lastTime = now
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "es-MX") ?? AVSpeechSynthesisVoice(language: "es-ES")
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        synth.speak(u)
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }
}
