import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

public enum CaptureError: Error, LocalizedError {
    case noDisplay
    case permissionDenied
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noDisplay: "Nenhum monitor contém a área escolhida."
        case .permissionDenied: "Sem permissão de Gravação de Tela."
        case .failed(let s): s
        }
    }
}

/// Captura de área com o ScreenCaptureKit.
///
/// O `SCShareableContent` custa dezenas de milissegundos, então o capturador guarda a lista de
/// monitores e só a refaz quando pedem (`refresh()`), por exemplo quando o HUD abre. Assim o
/// clique até a imagem fica só com o custo da captura em si.
public actor AreaCapturer {
    public enum Method: String, Sendable, CaseIterable {
        /// `SCScreenshotManager.captureImage(contentFilter:configuration:)` com `sourceRect`.
        case filter
        /// `SCScreenshotManager.captureImage(in:)` (macOS 15.2+), retângulo global direto.
        /// Mais rápido (~5 ms × ~12 ms), mas arredonda para pontos inteiros: numa seleção que
        /// começa em meio ponto no Retina a imagem sai com 1 linha/coluna a mais (Fase 0).
        /// Por isso o padrão é `.filter`.
        case rect
    }

    private var content: SCShareableContent?
    private let excludedBundleIDs: Set<String>

    public init(excludingBundleIDs: Set<String> = []) {
        self.excludedBundleIDs = excludingBundleIDs
    }

    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Relê monitores e janelas (chamar ao abrir o overlay, fora do caminho do clique).
    public func refresh() async throws {
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw AreaCapturer.hasPermission ? CaptureError.failed(error.localizedDescription) : CaptureError.permissionDenied
        }
    }

    /// Captura `rect` (pontos globais, espaço CoreGraphics) no monitor indicado.
    public func capture(rect: CGRect, on display: DisplayInfo, method: Method = .filter, showsCursor: Bool = false) async throws -> CGImage {
        switch method {
        case .rect:
            let aligned = ScreenGeometry.pixelAligned(rect.intersection(display.frame), scale: display.scale)
            guard #available(macOS 15.2, *) else { throw CaptureError.failed("captureImage(in:) exige macOS 15.2") }
            do { return try await SCScreenshotManager.captureImage(in: aligned) }
            catch { throw CaptureError.failed(error.localizedDescription) }
        case .filter:
            // Lista nova a cada captura, com janelas fora da tela também: o overlay (e a lupa) foi criado
            // depois do último refresh e, com a lista velha, escapava do filtro e saía no print.
            let fresh = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)) ?? content
            guard let fresh, let scDisplay = fresh.displays.first(where: { $0.displayID == display.id }) else {
                throw CaptureError.noDisplay
            }
            let filter = makeFilter(display: scDisplay, content: fresh)
            let source = ScreenGeometry.sourceRect(for: rect, on: display)
            let size = ScreenGeometry.pixelSize(of: source, scale: display.scale)
            let config = SCStreamConfiguration()
            config.sourceRect = source
            config.width = size.width
            config.height = size.height
            config.captureResolution = .best
            config.showsCursor = showsCursor
            config.colorSpaceName = CGColorSpace.displayP3
            config.ignoreShadowsDisplay = true
            do { return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
            catch { throw CaptureError.failed(error.localizedDescription) }
        }
    }

    /// Exclui o próprio app inteiro (não só as janelas que existiam no último `refresh`), assim
    /// overlay, Quick Access e contagem do timer nunca aparecem na captura.
    private func makeFilter(display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        let apps = content.applications.filter { excludedBundleIDs.contains($0.bundleIdentifier) }
        if !apps.isEmpty { return SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: []) }
        let excluded = content.windows.filter { excludedBundleIDs.contains($0.owningApplication?.bundleIdentifier ?? "") }
        return SCContentFilter(display: display, excludingWindows: excluded)
    }

    /// Uma janela inteira, mesmo se coberta por outras, na escala nativa. `shadow` inclui a
    /// sombra do macOS (com fundo transparente), como o ⌘⇧4 + Espaço do sistema.
    public func captureWindow(id: CGWindowID, shadow: Bool) async throws -> CGImage {
        try await refresh()
        guard let window = content?.windows.first(where: { $0.windowID == id }) else {
            throw CaptureError.failed("A janela fechou antes da captura.")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.captureResolution = .best
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = !shadow
        config.shouldBeOpaque = false
        config.colorSpaceName = CGColorSpace.displayP3
        do { return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
        catch { throw CaptureError.failed(error.localizedDescription) }
    }
}
