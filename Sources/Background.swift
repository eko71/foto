import AVFoundation

// Tarama sürerken sessiz ses çalarak uygulamanın ekran kilitliyken de çalışmasını sağlar
enum KeepAlive {
    static private(set) var active = false
    private static var player: AVAudioPlayer?
    private static var observer: NSObjectProtocol?

    static func start() {
        active = true
        // Arama veya alarm sesi kestiyse, bitince devam et
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.ended.rawValue { resume() }
        }
        resume()
    }

    static func stop() {
        active = false
        player?.stop()
        player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }

    private static func resume() {
        guard active else { return }
        let session = AVAudioSession.sharedInstance()
        // mixWithOthers: kullanıcının müziği kesilmez
        try? session.setCategory(.playback, mode: .default, options: .mixWithOthers)
        try? session.setActive(true)
        if player == nil { player = try? AVAudioPlayer(data: silence()) }
        player?.numberOfLoops = -1
        player?.play()
    }

    // 1 saniyelik sessiz WAV (8 kHz, 16 bit, tek kanal)
    private static func silence() -> Data {
        let size: UInt32 = 16000
        var d = Data()
        func text(_ s: String) { d.append(contentsOf: s.utf8) }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + size); text("WAVE")
        text("fmt "); u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        text("data"); u32(size)
        d.append(Data(count: Int(size)))
        return d
    }
}
