import AVFoundation
import AppKit

@MainActor
final class Reader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Side { case original, translated }
    @Published private(set) var speaking: Side?
    private let synthesizer = AVSpeechSynthesizer()
    private var active: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func play(_ text: String, language: TranslateLanguage, side: Side) {
        let shouldStop = speaking == side
        stop()
        guard !shouldStop, !text.isEmpty else { return }
        let sentence = AVSpeechUtterance(string: text)
        let lang = language == .auto ? TranslateLanguage.detect(text) : language
        if lang != .auto {
            sentence.voice =
                AVSpeechSynthesisVoice(language: lang.serviceCode)
                ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(lang.code + "-") }
        }
        active = sentence
        speaking = side
        synthesizer.speak(sentence)
    }

    func stop() {
        active = nil
        speaking = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let active = self.active, ObjectIdentifier(active) == identity else { return }
            self.speaking = nil
            self.active = nil
        }
    }
}
