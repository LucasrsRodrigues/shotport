import AppKit
import AVFoundation
import Observation

/// Permissões do macOS que o Shotport usa (tela 12). Só Gravação de Tela é obrigatória.
@MainActor
@Observable
public final class Permissions {
    public enum Kind: String, CaseIterable, Sendable { case screen, microphone, camera, accessibility }
    public enum Status: Sendable, Equatable { case granted, notDetermined, denied }

    public private(set) var status: [Kind: Status] = [:]
    /// A Gravação de Tela foi concedida depois que o app abriu: o macOS só a aplica após reabrir.
    public private(set) var screenNeedsRelaunch = false
    @ObservationIgnored private var screenRequested = false

    /// Para as capturas de tela do Figma (Snapshots): estados fixos, sem perguntar ao sistema.
    @ObservationIgnored var override: [Kind: Status]?

    public init() { refresh() }

    public func refresh() {
        if let override { status = override; return }
        let screen = CGPreflightScreenCaptureAccess()
        status[.screen] = screen ? .granted : (screenRequested ? .denied : .notDetermined)
        // Pediu e ainda não vê a permissão: às vezes o macOS só a aplica depois de reabrir o app.
        screenNeedsRelaunch = screenRequested && !screen
        status[.microphone] = Self.av(.audio)
        status[.camera] = Self.av(.video)
        status[.accessibility] = AXIsProcessTrusted() ? .granted : .notDetermined
    }

    public subscript(_ k: Kind) -> Status { status[k] ?? .notDetermined }

    public func request(_ k: Kind) {
        switch k {
        case .screen:
            screenRequested = true
            // Primeiro pedido mostra o alerta do sistema; depois disso só os Ajustes resolvem.
            if !CGRequestScreenCaptureAccess() { openSettings(k) }
        case .microphone, .camera:
            let type: AVMediaType = k == .microphone ? .audio : .video
            if AVCaptureDevice.authorizationStatus(for: type) == .notDetermined {
                AVCaptureDevice.requestAccess(for: type) { _ in Task { @MainActor in self.refresh() } }
            } else { openSettings(k) }
        case .accessibility:
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(opts) { openSettings(k) }
        }
        refresh()
    }

    /// Reabre o app (a permissão de Gravação de Tela vale a partir do próximo lançamento).
    public func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    public func openSettings(_ k: Kind) {
        let anchor = switch k {
        case .screen: "Privacy_ScreenCapture"
        case .microphone: "Privacy_Microphone"
        case .camera: "Privacy_Camera"
        case .accessibility: "Privacy_Accessibility"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }

    private static func av(_ t: AVMediaType) -> Status {
        switch AVCaptureDevice.authorizationStatus(for: t) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }
}
