import AppKit
import Capture
import Foundation
import Observation

/// Uma captura guardada no histórico (tela 10).
public struct HistoryItem: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case image, video, gif }

    public let id: UUID
    public var name: String          // nome do arquivo sem extensão
    public var ext: String
    public var kind: Kind
    public var date: Date
    public var app: String?
    public var mode: String
    public var width: Int
    public var height: Int
    public var bytes: Int64
    public var duration: Double?     // vídeo e GIF
    public var pinned = false
    public var annotated = false
    /// Onde a pessoa salvou (pasta de capturas), para "Mostrar no Finder".
    public var savedPath: String?
    /// Texto reconhecido (OCR no Mac) para a busca. `""` = já lido, sem texto; `nil` = ainda não lido.
    public var text: String?

    public var badge: String {
        switch kind {
        case .image: ext.uppercased() == "JPG" ? "JPEG" : ext.uppercased()
        case .video, .gif: "\(kind == .gif ? "GIF" : ext.uppercased()) · \(Self.clock(duration ?? 0))"
        }
    }

    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

public enum HistoryFilter: Hashable, Sendable {
    case all, images, videos, gifs, pinned, annotated, app(String)

    public var title: String {
        switch self {
        case .all: "Tudo"
        case .images: "Imagens"
        case .videos: "Vídeos"
        case .gifs: "GIFs"
        case .pinned: "Fixados"
        case .annotated: "Com anotações"
        case .app(let a): a
        }
    }

    func matches(_ i: HistoryItem) -> Bool {
        switch self {
        case .all: true
        case .images: i.kind == .image
        case .videos: i.kind == .video
        case .gifs: i.kind == .gif
        case .pinned: i.pinned
        case .annotated: i.annotated
        case .app(let a): i.app == a
        }
    }
}

/// Histórico local: cópias dos arquivos + miniaturas + `index.json` em
/// ~/Library/Application Support/Shotport/History. A busca por texto (OCR com FTS5) chega
/// com a captura de texto na Onda 4; por enquanto busca no nome e no app.
@MainActor
@Observable
public final class HistoryStore {
    public private(set) var items: [HistoryItem] = []   // mais nova primeiro
    @ObservationIgnored public let dir: URL

    public static var defaultDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shotport/History", isDirectory: true)
    }

    public init(dir: URL = HistoryStore.defaultDir) {
        self.dir = dir
        for sub in ["files", "thumbs"] {
            try? FileManager.default.createDirectory(at: dir.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        if let data = try? Data(contentsOf: indexURL),
           let list = try? Self.decoder.decode([HistoryItem].self, from: data) {
            items = list
        }
    }

    private var indexURL: URL { dir.appendingPathComponent("index.json") }
    public func fileURL(_ i: HistoryItem) -> URL { dir.appendingPathComponent("files/\(i.id.uuidString).\(i.ext)") }
    public func thumbURL(_ i: HistoryItem) -> URL { dir.appendingPathComponent("thumbs/\(i.id.uuidString).jpg") }

    /// Guarda uma cópia do arquivo salvo e a miniatura.
    @discardableResult
    public func add(file: URL, thumbnail: CGImage?, kind: HistoryItem.Kind = .image, app: String?, mode: String,
                    pixelSize: CGSize, date: Date = Date(), duration: Double? = nil) -> HistoryItem? {
        var item = HistoryItem(id: UUID(), name: file.deletingPathExtension().lastPathComponent, ext: file.pathExtension.lowercased(),
                               kind: kind, date: date, app: app, mode: mode, width: Int(pixelSize.width), height: Int(pixelSize.height),
                               bytes: 0, duration: duration, savedPath: file.path)
        do {
            try FileManager.default.copyItem(at: file, to: fileURL(item))
            item.bytes = (try? FileManager.default.attributesOfItem(atPath: fileURL(item).path)[.size] as? Int64) ?? 0
        } catch { return nil }
        if let thumbnail { Self.writeJPEG(thumbnail, to: thumbURL(item)) }
        items.insert(item, at: 0)
        save()
        if kind == .image { indexText(item.id) }
        return item
    }

    // MARK: Texto para a busca (OCR em segundo plano, nada sai do Mac)

    /// Lê o texto de uma captura e guarda no índice.
    public func indexText(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let url = fileURL(item)
        Task { @MainActor [weak self] in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
            let r = await TextReader.read(img, fast: false)
            self?.storeText(id, (r.lines + r.codes).joined(separator: "\n"))
        }
    }

    func storeText(_ id: UUID, _ text: String) {
        guard let k = items.firstIndex(where: { $0.id == id }) else { return }
        items[k].text = text
        save()
    }

    /// Capturas de antes da Onda 4 (ou que fecharam o app no meio) ainda sem texto.
    public func indexMissing(limit: Int = 50) {
        for i in items.filter({ $0.kind == .image && $0.text == nil }).prefix(limit) { indexText(i.id) }
    }

    // MARK: Projeto editável (decisão em aberto 4: JSON + PNG original, aqui no histórico)

    public func projectURL(_ id: UUID) -> URL { dir.appendingPathComponent("projects/\(id.uuidString).json") }
    public func originalURL(_ id: UUID) -> URL { dir.appendingPathComponent("projects/\(id.uuidString)-original.png") }

    /// Depois de salvar no editor: a cópia do histórico vira a versão anotada e o original +
    /// anotações ficam guardados para reabrir editável.
    public func saveAnnotated(_ id: UUID, rendered: URL, thumbnail: CGImage, pixelSize: CGSize, original: CGImage, markup: Data) {
        guard let k = items.firstIndex(where: { $0.id == id }) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("projects"), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: originalURL(id).path), let dest = CGImageDestinationCreateWithURL(originalURL(id) as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, original, nil)
            CGImageDestinationFinalize(dest)
        }
        try? markup.write(to: projectURL(id), options: .atomic)
        var item = items[k]
        let newExt = rendered.pathExtension.lowercased()
        try? fm.removeItem(at: fileURL(item))
        item.ext = newExt
        item.name = rendered.deletingPathExtension().lastPathComponent
        try? fm.copyItem(at: rendered, to: fileURL(item))
        item.bytes = (try? fm.attributesOfItem(atPath: fileURL(item).path)[.size] as? Int64) ?? item.bytes
        item.width = Int(pixelSize.width); item.height = Int(pixelSize.height)
        item.annotated = true
        item.text = nil
        item.savedPath = rendered.path
        Self.writeJPEG(thumbnail, to: thumbURL(item))
        items[k] = item
        save()
        indexText(id)
    }

    /// Original + anotações, se a captura já foi editada.
    public func project(_ id: UUID) -> (image: CGImage, markup: Data)? {
        guard let data = try? Data(contentsOf: projectURL(id)),
              let src = CGImageSourceCreateWithURL(originalURL(id) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return (img, data)
    }

    public func delete(_ ids: Set<UUID>) {
        for i in items where ids.contains(i.id) {
            try? FileManager.default.trashItem(at: fileURL(i), resultingItemURL: nil)
            try? FileManager.default.removeItem(at: thumbURL(i))
            try? FileManager.default.removeItem(at: projectURL(i.id))
            try? FileManager.default.removeItem(at: originalURL(i.id))
        }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    public func togglePin(_ id: UUID) {
        guard let k = items.firstIndex(where: { $0.id == id }) else { return }
        items[k].pinned.toggle()
        save()
    }

    /// Apaga o que passou do prazo (0 = guardar sempre). Fixados ficam. Retorna quantos saíram.
    @discardableResult
    public func prune(retentionDays: Int, now: Date = Date()) -> Int {
        guard retentionDays > 0 else { return 0 }
        let limit = now.addingTimeInterval(-Double(retentionDays) * 86_400)
        let old = Set(items.filter { !$0.pinned && $0.date < limit }.map(\.id))
        if !old.isEmpty {
            for i in items where old.contains(i.id) {
                try? FileManager.default.removeItem(at: fileURL(i))
                try? FileManager.default.removeItem(at: thumbURL(i))
                try? FileManager.default.removeItem(at: projectURL(i.id))
                try? FileManager.default.removeItem(at: originalURL(i.id))
            }
            items.removeAll { old.contains($0.id) }
            save()
        }
        return old.count
    }

    public func clear() { delete(Set(items.map(\.id))) }

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var apps: [(name: String, count: Int)] {
        Dictionary(grouping: items.compactMap(\.app), by: { $0 }).map { ($0.key, $0.value.count) }.sorted { $0.count > $1.count }
    }

    public func count(_ f: HistoryFilter) -> Int { items.filter(f.matches).count }

    /// Filtro + busca (nome, app e modo; sem acento e sem caixa).
    public func results(_ f: HistoryFilter, query: String) -> [HistoryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return items.filter { i in
            guard f.matches(i) else { return false }
            guard !q.isEmpty else { return true }
            return [i.name, i.app ?? "", i.mode, i.text ?? ""].contains { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
        }
    }

    /// Grupos "Hoje", "Ontem" e depois a data por extenso.
    public static func sections(_ list: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> [(title: String, items: [HistoryItem])] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.setLocalizedDateFormatFromTemplate("d MMMM yyyy")
        var out: [(String, [HistoryItem])] = []
        for i in list {
            let title: String
            if calendar.isDate(i.date, inSameDayAs: now) { title = "Hoje" }
            else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(i.date, inSameDayAs: y) { title = "Ontem" }
            else { title = f.string(from: i.date) }
            if out.last?.0 == title { out[out.count - 1].1.append(i) } else { out.append((title, [i])) }
        }
        return out
    }

    private func save() {
        guard let data = try? Self.encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    static func writeJPEG(_ img: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(dest)
    }
}
