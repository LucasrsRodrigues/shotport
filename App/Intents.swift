import AppIntents
import AppUI
import Foundation

// App Intents (Onda 10): ações no app Atalhos e no Spotlight. As capturas devolvem o arquivo,
// então dá para encadear ("Capturar tela cheia" → "Enviar por Mensagens"…).

struct ShotportIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

@MainActor
private func capture(_ action: CaptureAction) async throws -> IntentFile {
    guard let app = AppController.shared else { throw ShotportIntentError(message: "O Shotport ainda está abrindo. Tente de novo.") }
    switch await app.performAndWait(action) {
    case .file(let url): return IntentFile(fileURL: url, filename: url.lastPathComponent)
    case .text: throw ShotportIntentError(message: "A ação devolveu texto em vez de arquivo.")
    case .cancelled: throw ShotportIntentError(message: "Captura cancelada.")
    case .failed(let m): throw ShotportIntentError(message: m)
    }
}

struct CaptureAreaIntent: AppIntent {
    static let title: LocalizedStringResource = "Capturar área"
    static let description = IntentDescription("Seleciona uma área da tela e devolve a imagem.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> { .result(value: try await capture(.area)) }
}

struct CaptureWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Capturar janela"
    static let description = IntentDescription("Clique numa janela para capturá-la.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> { .result(value: try await capture(.window)) }
}

struct CaptureFullscreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Capturar tela cheia"
    static let description = IntentDescription("Captura a tela inteira e devolve a imagem.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> { .result(value: try await capture(.fullscreen)) }
}

struct CaptureTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Capturar texto"
    static let description = IntentDescription("Reconhece o texto de uma área (no Mac) e devolve como texto.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let app = AppController.shared else { throw ShotportIntentError(message: "O Shotport ainda está abrindo. Tente de novo.") }
        switch await app.performAndWait(.text) {
        case .text(let t): return .result(value: t)
        case .cancelled: throw ShotportIntentError(message: "Captura cancelada.")
        case .failed(let m): throw ShotportIntentError(message: m)
        case .file: throw ShotportIntentError(message: "Nenhum texto encontrado.")
        }
    }
}

struct RecordScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Gravar a tela"
    static let description = IntentDescription("Abre a seleção para gravar a tela. Use \"Parar gravação\" para terminar.")
    @MainActor func perform() async throws -> some IntentResult {
        AppController.shared?.perform(.recordScreen)
        return .result()
    }
}

struct StopRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Parar gravação"
    @MainActor func perform() async throws -> some IntentResult {
        AppController.shared?.stopRecording()
        return .result()
    }
}

struct OpenHistoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Abrir o Histórico"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        AppController.shared?.showHistory()
        return .result()
    }
}

struct ShotportShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CaptureAreaIntent(), phrases: ["Capturar área no \(.applicationName)"], shortTitle: "Capturar área", systemImageName: "rectangle.dashed")
        AppShortcut(intent: CaptureFullscreenIntent(), phrases: ["Capturar tela cheia no \(.applicationName)"], shortTitle: "Tela cheia", systemImageName: "display")
        AppShortcut(intent: CaptureWindowIntent(), phrases: ["Capturar janela no \(.applicationName)"], shortTitle: "Capturar janela", systemImageName: "macwindow")
        AppShortcut(intent: CaptureTextIntent(), phrases: ["Capturar texto no \(.applicationName)"], shortTitle: "Capturar texto", systemImageName: "text.viewfinder")
        AppShortcut(intent: RecordScreenIntent(), phrases: ["Gravar a tela no \(.applicationName)"], shortTitle: "Gravar a tela", systemImageName: "record.circle")
        AppShortcut(intent: StopRecordingIntent(), phrases: ["Parar gravação no \(.applicationName)"], shortTitle: "Parar gravação", systemImageName: "stop.circle")
        AppShortcut(intent: OpenHistoryIntent(), phrases: ["Abrir histórico do \(.applicationName)"], shortTitle: "Histórico", systemImageName: "clock.arrow.circlepath")
    }
}
