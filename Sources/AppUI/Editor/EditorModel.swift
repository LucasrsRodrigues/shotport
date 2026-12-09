import Annotation
import AppKit
import Observation

/// Estilo lembrado por ferramenta (tela 05 item 3: "valores lembrados por ferramenta").
struct ToolStyle: Codable, Equatable {
    var color: RGBA = .red
    /// Espessura em pontos (×escala na imagem).
    var width: Double = 3
    var shadow = true
    var arrowStyle: ArrowStyle = .classic
    var textStyle: TextStyle = .solid
    /// Tamanho do texto em pontos.
    var fontSize: Double = 16
    var safe = false

    static func defaults(_ t: Tool) -> ToolStyle {
        var s = ToolStyle()
        switch t {
        case .highlighter: s.color = RGBA.palette[2]; s.width = 5; s.shadow = false
        case .pen: s.width = 3
        case .counter: s.width = 3
        case .rect, .ellipse, .line: s.width = 3
        default: break
        }
        return s
    }
}

/// Estado de um editor aberto: imagem original + Markup (o que vai para o undo e o projeto).
@MainActor
@Observable
final class EditorModel {
    let image: CGImage
    let opaque: CGRect?
    var markup: Markup { didSet { redraw() } }
    var tool: Tool = .arrow { didSet { if tool != oldValue { toolChanged(from: oldValue) } } }
    var selectedID: UUID? { didSet { redraw() } }
    var editingTextID: UUID?
    var cropDraft: CGRect? { didSet { redraw() } }
    var zoomPercent = 100
    // Medidas (tela 16): só consulta, fora do undo, do projeto e da imagem salva.
    var measure: CGRect? { didSet { redraw() } }
    var showRulers = false { didSet { redraw() } }
    var guidesX: [CGFloat] = [] { didSet { redraw() } }
    var guidesY: [CGFloat] = [] { didSet { redraw() } }
    var measureUnit: Measure.Unit = Measure.Unit(rawValue: UserDefaults.standard.string(forKey: "measureUnit") ?? "") ?? .px {
        didSet { UserDefaults.standard.set(measureUnit.rawValue, forKey: "measureUnit"); redraw() }
    }
    @ObservationIgnored var optionHeld = false { didSet { if optionHeld != oldValue { redraw() } } }
    /// Pixel sob o cursor (para a lupa), em coordenadas da imagem.
    @ObservationIgnored var cursor: CGPoint?
    @ObservationIgnored private lazy var rgba: [UInt8] = {
        let w = image.width, h = image.height
        var b = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return b
    }()

    /// Cor do pixel (x, y), com y para baixo; nil fora da imagem.
    func color(at p: CGPoint) -> (Int, Int, Int)? {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        let i = (y * image.width + x) * 4
        return (Int(rgba[i]), Int(rgba[i + 1]), Int(rgba[i + 2]))
    }

    var distances: Measure.Distances? {
        measure.map { Measure.distances($0, in: imageSize, guidesX: guidesX, guidesY: guidesY) }
    }

    func measureText(_ px: CGFloat) -> String { Measure.format(px, unit: measureUnit, scale: markup.scale) + " " + measureUnit.rawValue }
    var styles: [Tool: ToolStyle]
    var title: String
    var fileURL: URL?
    var historyID: UUID?
    private(set) var savedMarkup: Markup

    @ObservationIgnored let renderer = Renderer()
    @ObservationIgnored var redraw: () -> Void = {}
    @ObservationIgnored private var undoStack: [Markup] = []
    @ObservationIgnored private var redoStack: [Markup] = []
    var canUndo = false
    var canRedo = false
    /// Último fundo usado (tela 06: "lembrado para as próximas capturas").
    @ObservationIgnored static var lastBackground: Background? = {
        UserDefaults.standard.data(forKey: "editorLastBackground").flatMap { try? JSONDecoder().decode(Background.self, from: $0) }
    }()

    init(image: CGImage, markup: Markup, title: String, fileURL: URL?, historyID: UUID?) {
        self.image = image
        self.opaque = Renderer.opaqueBounds(image)
        self.markup = markup
        self.savedMarkup = markup
        self.title = title
        self.fileURL = fileURL
        self.historyID = historyID
        let stored = UserDefaults.standard.data(forKey: "editorStyles").flatMap { try? JSONDecoder().decode([String: ToolStyle].self, from: $0) } ?? [:]
        styles = Dictionary(uniqueKeysWithValues: Tool.allCases.map { ($0, stored[$0.rawValue] ?? ToolStyle.defaults($0)) })
        // Texto proporcional à imagem: ~1/40 da altura em pontos, entre 14 e 48.
        if stored[Tool.text.rawValue] == nil {
            styles[.text]?.fontSize = min(48, max(14, Double(image.height) / markup.scale / 40).rounded())
        }
    }

    var isDirty: Bool { markup != savedMarkup }
    func markSaved() { savedMarkup = markup }

    var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    var outputSize: CGSize { Renderer.layout(imageSize: imageSize, markup: markup, opaqueBounds: opaque).output }

    var selected: Annotation? { markup.annotations.first { $0.id == selectedID } }

    // MARK: Undo (ilimitado na sessão)

    /// Guarda o estado antes de uma mudança (um gesto inteiro = um passo de undo).
    func checkpoint() {
        undoStack.append(markup)
        redoStack.removeAll()
        canUndo = true; canRedo = false
    }

    func change(_ f: (inout Markup) -> Void) {
        checkpoint()
        f(&markup)
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(markup)
        markup = prev
        if selected == nil { selectedID = nil }
        canUndo = !undoStack.isEmpty; canRedo = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(markup)
        markup = next
        canUndo = true; canRedo = !redoStack.isEmpty
    }

    /// Desfaz o último checkpoint sem ir para o redo (gesto que não criou nada).
    func dropCheckpoint() {
        guard let prev = undoStack.popLast() else { return }
        markup = prev
        canUndo = !undoStack.isEmpty
    }

    // MARK: Estilo

    /// Ferramenta cujo estilo o inspetor mostra: a do objeto selecionado ou a ativa.
    var styleTool: Tool { selected.flatMap { Tool(rawValue: $0.kind.rawValue) } ?? tool }

    var style: ToolStyle {
        get { styles[styleTool] ?? ToolStyle() }
        set { setStyle(newValue) }
    }

    func setStyle(_ s: ToolStyle) {
        let t = styleTool
        styles[t] = s
        let enc = Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value) })
        UserDefaults.standard.set(try? JSONEncoder().encode(enc), forKey: "editorStyles")
        if let id = selectedID, let i = markup.annotations.firstIndex(where: { $0.id == id }) {
            var a = markup.annotations[i]
            apply(s, to: &a)
            if a != markup.annotations[i] { change { $0.annotations[i] = a } }
        }
    }

    func apply(_ s: ToolStyle, to a: inout Annotation) {
        a.color = s.color
        a.width = s.width * markup.scale
        a.shadow = s.shadow
        a.arrowStyle = s.arrowStyle
        a.textStyle = s.textStyle
        a.fontSize = s.fontSize * markup.scale
        a.safe = s.safe
    }

    func newAnnotation(_ kind: Annotation.Kind) -> Annotation {
        var a = Annotation(kind: kind)
        apply(styles[Tool(rawValue: kind.rawValue) ?? .arrow] ?? ToolStyle(), to: &a)
        if kind == .counter { a.number = markup.nextCounter }
        return a
    }

    // MARK: Ações

    func deleteSelected() {
        guard let id = selectedID else { return }
        change { $0.annotations.removeAll { $0.id == id } }
        selectedID = nil
    }

    func duplicateSelected() {
        guard var a = selected else { return }
        a.id = UUID()
        a.translate(12 * markup.scale, 12 * markup.scale)
        if a.kind == .counter { a.number = markup.nextCounter }
        change { $0.annotations.append(a) }
        selectedID = a.id
    }

    func nudgeSelected(_ dx: CGFloat, _ dy: CGFloat) {
        guard let id = selectedID, let i = markup.annotations.firstIndex(where: { $0.id == id }) else { return }
        change { $0.annotations[i].translate(dx * $0.scale, dy * $0.scale) }
    }

    func applyCrop() {
        guard let c = cropDraft?.integral, c.width >= 4, c.height >= 4 else { cropDraft = nil; return }
        change { $0.crop = c }
        cropDraft = nil
        tool = .select
    }

    func removeCrop() { change { $0.crop = nil }; cropDraft = nil }

    func setBackground(_ bg: Background?) {
        change { $0.background = bg }
        if let bg {
            Self.lastBackground = bg
            UserDefaults.standard.set(try? JSONEncoder().encode(bg), forKey: "editorLastBackground")
        }
    }

    func updateBackground(_ f: (inout Background) -> Void) {
        guard var bg = markup.background else { return }
        f(&bg)
        setBackground(bg)
    }

    private func toolChanged(from old: Tool) {
        if old == .crop { cropDraft = nil }
        if old == .measure { measure = nil; cursor = nil }
        if tool == .crop { cropDraft = markup.crop ?? CGRect(origin: .zero, size: imageSize) }
        if tool == .background, markup.background == nil { setBackground(Self.lastBackground ?? Background.presets[1]) }
        if tool != .select { selectedID = nil }
        redraw()
    }

    func render() -> CGImage? { renderer.render(image: image, markup: markup) }

    var annotationCount: Int { markup.annotations.count }
}
