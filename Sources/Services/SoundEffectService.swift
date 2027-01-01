import AVFoundation
import Foundation

@MainActor
final class SoundEffectService {
    static let shared = SoundEffectService()

    private var player: AVAudioPlayer?

    private init() {}

    func playTrashCleanChill() {
        #if os(iOS)
        // Respects hardware mute switch & mixes cleanly over Spotify / Apple Music
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        #endif

        guard let url = Bundle.main.url(forResource: "trash_clean_chill", withExtension: "wav")
                ?? Bundle.main.url(forResource: "trash_clean_chill", withExtension: "wav", subdirectory: "Sounds") else {
            return
        }

        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.volume = 0.42
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
        } catch {
            // Silently ignore audio errors so deletion flow is never disrupted
        }
    }
}
