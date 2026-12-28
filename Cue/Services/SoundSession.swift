import AVFoundation

/// The phone's audio, which reading aloud (`Speech`) and listening (`Dictation`) each take while they need it and then
/// give back, for what other apps play to come up again: taken and never given back, music turned down for a word read
/// stayed down until Cue was closed (found 2026-12-22).
///
/// Taken and given back one at a time, and off the main thread, which either can hold up for longer than a frame, in the
/// middle of a swipe in review. What one gives back late, another may have taken since: that is left alone. The Mac has no
/// such thing; its apps' sounds simply mix.
actor SoundSession {
    static let shared = SoundSession()

    enum Use {
        /// Playback, so the phone's silent mode doesn't silence it. Unasked, it plays along with whatever else is playing;
        /// tapped for, it turns that down meanwhile.
        case reading(unasked: Bool)
        case listening
    }

    /// Counted up each time the audio is taken: what the last to take it gives back with.
    private var taken = 0

    /// Takes the audio for `use`, and returns what to give it back with. When it can't be had (a call has it), whoever
    /// took it last still gives it back.
    func take(for use: Use) throws -> Int {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        switch use {
        case .reading(let unasked):
            try session.setCategory(.playback, mode: .spokenAudio, options: unasked ? [.mixWithOthers] : [.duckOthers])
        case .listening:
            try session.setCategory(.record, mode: .default)
            // The phone's haptics are otherwise silent while its microphone is on, and a finger slid off Add a Word is
            // told by one that letting go says nothing (`HoldToSpeak`).
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        }
        try session.setActive(true)
        #endif
        taken += 1
        return taken
    }

    /// Gives the audio back after `pause`, unless it has been taken again since `take` returned `number`.
    func giveBack(_ number: Int, after pause: Duration = .zero) async {
        if pause > .zero { try? await Task.sleep(for: pause) }
        guard number == taken else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
