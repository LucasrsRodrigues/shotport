import CoreGraphics
import Foundation
import Vision

/// OCR e QR no próprio Mac (Vision). Nada sai do computador.
public enum TextReader {
    public struct Result: Sendable, Equatable {
        /// Linhas na ordem de leitura (de cima para baixo, da esquerda para a direita).
        public var lines: [String]
        /// Conteúdo dos códigos QR/de barras encontrados.
        public var codes: [String]

        public var text: String { lines.joined(separator: "\n") }
        public var isEmpty: Bool { lines.isEmpty && codes.isEmpty }
    }

    /// `fast` para indexar o histórico em segundo plano; `accurate` (padrão) para o OCR que a pessoa pediu.
    public static func read(_ image: CGImage, fast: Bool = false, languages: [String] = ["pt-BR", "en-US"]) async -> Result {
        await withCheckedContinuation { (cont: CheckedContinuation<Result, Never>) in
            DispatchQueue.global(qos: fast ? .utility : .userInitiated).async {
                cont.resume(returning: readSync(image, fast: fast, languages: languages))
            }
        }
    }

    public static func readSync(_ image: CGImage, fast: Bool = false, languages: [String] = ["pt-BR", "en-US"]) -> Result {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = fast ? .fast : .accurate
        text.usesLanguageCorrection = !fast
        text.recognitionLanguages = languages
        text.automaticallyDetectsLanguage = true
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform(fast ? [text] : [text, codes]) } catch {
            // O nível preciso às vezes falha quando o Neural Engine está indisponível; tenta o rápido.
            if !fast { return readSync(image, fast: true, languages: languages) }
            return Result(lines: [], codes: [])
        }
        let obs = (text.results ?? []).compactMap { o -> Line? in
            guard let s = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
            return Line(text: s, box: o.boundingBox)
        }
        let found = (codes.results ?? []).compactMap(\.payloadStringValue)
        var seen = Set<String>()
        return Result(lines: arrange(obs), codes: found.filter { seen.insert($0).inserted })
    }

    struct Line { var text: String; var box: CGRect }

    /// Junta pedaços que estão na mesma altura numa linha só (Vision devolve colunas separadas).
    static func arrange(_ items: [Line]) -> [String] {
        // Vision: origem embaixo à esquerda, normalizado. Ordena de cima para baixo.
        let sorted = items.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Line]] = []
        for it in sorted {
            if let i = rows.indices.last, let ref = rows[i].first,
               abs(ref.box.midY - it.box.midY) < min(ref.box.height, it.box.height) * 0.5 {
                rows[i].append(it)
            } else {
                rows.append([it])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }
}
