import AppKit
import ApplicationServices
import MediaPlayer

/// Teclas de mídia (⏯ F8, ⏭ F9) controlam a gravação enquanto ela existe; depois voltam para o Música/Spotify.
///
/// Com Acessibilidade liberada, um event tap pega a tecla antes de todo mundo (e o Música não começa a tocar).
/// Sem ela, o Shotport vira o app "Tocando Agora" e recebe as teclas pelo MPRemoteCommandCenter.
@MainActor
final class MediaKeys {
    enum Key { case playPause, next, previous }
    var onKey: (Key) -> Void = { _ in }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var active = false

    func start() {
        guard !active else { return }
        active = true
        startTap()
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.fire(.playPause); return .success }
        c.playCommand.addTarget { [weak self] _ in self?.fire(.playPause); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.fire(.playPause); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.fire(.next); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.fire(.previous); return .success }
        update(paused: false, elapsed: 0)
    }

    func stop() {
        guard active else { return }
        active = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        let c = MPRemoteCommandCenter.shared()
        for cmd in [c.togglePlayPauseCommand, c.playCommand, c.pauseCommand, c.nextTrackCommand, c.previousTrackCommand] { cmd.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// "Tocando Agora" mostra a gravação (e é o que faz o macOS mandar as teclas para cá).
    func update(paused: Bool, elapsed: Double) {
        guard active else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: paused ? "Gravação pausada" : "Gravando a tela",
            MPMediaItemPropertyArtist: "Shotport · ⏯ pausa · ⏭ para e salva",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
        ]
        MPNowPlayingInfoCenter.default().playbackState = paused ? .paused : .playing
    }

    private var lastFire = Date.distantPast
    private func fire(_ k: Key) {
        // O tap e o MPRemoteCommandCenter podem avisar a mesma tecla.
        guard Date().timeIntervalSince(lastFire) > 0.25 else { return }
        lastFire = Date()
        onKey(k)
    }

    // MARK: Event tap (precisa de Acessibilidade)

    private func startTap() {
        guard AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1) << 14   // NX_SYSDEFINED
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, info in
            guard type.rawValue == 14, let info, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            let code = Int((ns.data1 & 0xFFFF_0000) >> 16)
            let down = ((ns.data1 & 0xFF00) >> 8) == 0xA
            let key: MediaKeys.Key? = switch code {
            case 16: .playPause      // NX_KEYTYPE_PLAY
            case 17, 19: .next       // NEXT / FAST
            case 18, 20: .previous   // PREVIOUS / REWIND
            default: nil
            }
            guard let key else { return Unmanaged.passUnretained(event) }
            if down {
                let ptr = UInt(bitPattern: info)
                DispatchQueue.main.async {
                    let me = Unmanaged<MediaKeys>.fromOpaque(UnsafeRawPointer(bitPattern: ptr)!).takeUnretainedValue()
                    me.fire(key)
                }
            }
            return nil   // engole a tecla: o Música não começa a tocar no meio da gravação
        }, userInfo: me) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}
