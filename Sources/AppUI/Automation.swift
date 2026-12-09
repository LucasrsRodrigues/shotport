import Foundation

/// Links `shotport://` (Ajustes › Avançado › Automação, tela 11d), no estilo x-callback-url:
/// `shotport://capture/area?x-success=meetport://attach` → depois da captura o Shotport abre
/// `meetport://attach?file=<caminho>`. Cancelou → `x-cancel`; falhou → `x-error?errorMessage=…`.
public struct ShotportLink: Equatable, Sendable {
    public enum Command: Equatable, Sendable {
        case run(CaptureAction)
        case stopRecording
        case settings
    }

    public var command: Command
    public var success: URL?
    public var error: URL?
    public var cancel: URL?

    /// O que espera um resultado (arquivo ou texto) para devolver no x-success.
    public var returnsResult: Bool {
        switch command {
        case .run(let a): [.area, .window, .fullscreen, .scrolling, .timer, .text, .recordScreen, .recordGIF].contains(a)
        default: false
        }
    }

    public static func parse(_ url: URL) -> ShotportLink? {
        guard url.scheme?.lowercased() == "shotport", let host = url.host()?.lowercased() else { return nil }
        let parts = [host] + url.pathComponents.filter { $0 != "/" }.map { $0.lowercased() }
        let command: Command
        switch (parts.first, parts.dropFirst().first) {
        case ("capture", "area"): command = .run(.area)
        case ("capture", "window"): command = .run(.window)
        case ("capture", "fullscreen"): command = .run(.fullscreen)
        case ("capture", "scrolling"): command = .run(.scrolling)
        case ("capture", "timer"): command = .run(.timer)
        case ("capture", "text"): command = .run(.text)
        case ("capture", "translate"): command = .run(.translate)
        case ("record", "screen"): command = .run(.recordScreen)
        case ("record", "gif"): command = .run(.recordGIF)
        case ("record", "stop"): command = .stopRecording
        case ("open", "history"): command = .run(.history)
        case ("open", "settings"): command = .settings
        case ("all-in-one", _): command = .run(.allInOne)
        default: return nil
        }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func cb(_ name: String) -> URL? { allowedCallback(q.first { $0.name == name }?.value) }
        return ShotportLink(command: command, success: cb("x-success"), error: cb("x-error"), cancel: cb("x-cancel"))
    }

    /// Só esquemas de app: um site (http/https) ou `file:` não pode receber o caminho das capturas.
    static func allowedCallback(_ s: String?) -> URL? {
        guard let s, let url = URL(string: s), let scheme = url.scheme?.lowercased() else { return nil }
        let blocked: Set<String> = ["http", "https", "file", "javascript", "data", "ftp", "shotport"]
        return blocked.contains(scheme) ? nil : url
    }

    /// Acrescenta parâmetros ao link de retorno (mantém os que já existem).
    public static func callback(_ base: URL, _ items: [URLQueryItem]) -> URL {
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        c.queryItems = (c.queryItems ?? []) + items
        return c.url ?? base
    }

    /// Para "Copiar lista" nos Ajustes.
    public static let catalog: [(String, String)] = [
        ("shotport://capture/area", "Selecionar uma área"),
        ("shotport://capture/window", "Capturar uma janela"),
        ("shotport://capture/fullscreen", "Tela cheia"),
        ("shotport://capture/scrolling", "Captura com rolagem"),
        ("shotport://capture/timer", "Área com timer de 5 s"),
        ("shotport://capture/text", "Reconhecer texto (OCR)"),
        ("shotport://capture/translate", "Traduzir uma área"),
        ("shotport://record/screen", "Gravar a tela"),
        ("shotport://record/gif", "Gravar GIF"),
        ("shotport://record/stop", "Parar a gravação"),
        ("shotport://all-in-one", "Abrir o HUD All-in-One"),
        ("shotport://open/history", "Abrir o Histórico"),
        ("shotport://open/settings", "Abrir os Ajustes"),
    ]

    public static var catalogText: String {
        "# Links do Shotport. Acrescente ?x-success=<app>://… para receber ?file=<caminho> (ou ?text= no OCR).\n"
            + catalog.map { "\($0.0)  — \($0.1)" }.joined(separator: "\n")
    }
}

/// O que uma automação (link ou App Intent) recebe de volta.
public enum AutomationResult: Sendable, Equatable {
    case file(URL)
    case text(String)
    case cancelled
    case failed(String)
}
