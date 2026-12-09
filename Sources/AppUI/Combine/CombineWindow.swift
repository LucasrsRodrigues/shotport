import AppKit
import Annotation
import DesignSystem
import SwiftUI

/// Estado da janela Combinar (tela 15).
@MainActor
@Observable
final class CombineModel {
    struct Item: Identifiable {
        let id = UUID()
        var name: String
        var image: CGImage
    }

    var items: [Item]
    var selected: UUID?
    var spec = CombineSpec()
    var preview: CGImage?
    @ObservationIgnored private var renderTask: Task<Void, Never>?

    init(items: [Item], scale: Double) {
        self.items = items
        spec.scale = scale
        selected = items.first?.id
        refresh()
    }

    var outputSize: CGSize { Combine.layout(items.map { CGSize(width: $0.image.width, height: $0.image.height) }, spec: spec).canvas }

    /// Prévia reduzida fora da main thread; rápida o bastante para seguir os sliders.
    func refresh() {
        renderTask?.cancel()
        let images = items.map(\.image), spec = spec
        renderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            let img = await Self.render(images, spec)
            guard !Task.isCancelled else { return }
            self?.preview = img
        }
    }

    @concurrent nonisolated static func render(_ images: [CGImage], _ spec: CombineSpec) async -> CGImage? {
        Combine.render(images, spec: spec, maxSide: 1600)
    }

    func move(_ id: UUID, by d: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard items.indices.contains(j) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { items.swapAt(i, j) }
        refresh()
    }

    func move(_ id: UUID, before target: UUID) {
        guard id != target, let i = items.firstIndex(where: { $0.id == id }) else { return }
        let it = items.remove(at: i)
        let j = items.firstIndex(where: { $0.id == target }) ?? items.count
        withAnimation(.easeInOut(duration: 0.2)) { items.insert(it, at: j) }
        refresh()
    }

    func finalImage() -> CGImage? { Combine.render(items.map(\.image), spec: spec) }
}

@MainActor
final class CombineWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let model: CombineModel
    var onSave: (CGImage, CGFloat) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    private var keyMonitor: Any?

    init(model: CombineModel) {
        self.model = model
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 900, height: 560)
        window.delegate = self
        window.contentView = NSHostingView(rootView: CombineView(model: model, onSave: { [weak self] in self?.save() }))
        window.center()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            let cmd = e.modifierFlags.contains(.command)
            switch (e.keyCode, cmd) {
            case (123, true): if let s = model.selected { model.move(s, by: -1) }; return nil   // ⌘←
            case (124, true): if let s = model.selected { model.move(s, by: 1) }; return nil    // ⌘→
            case (1, true): self.save(); return nil                                             // ⌘S
            case (53, false): self.window.performClose(nil); return nil
            default: return e
            }
        }
    }

    func save() {
        guard let img = model.finalImage() else { NSSound.beep(); return }
        onSave(img, CGFloat(model.spec.scale))
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        onClose()
    }
}

struct CombineView: View {
    @Bindable var model: CombineModel
    var onSave: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            orderStrip
            Rectangle().fill(DS.separator).frame(height: 1)
            HStack(spacing: 0) {
                stage
                Rectangle().fill(DS.separator).frame(width: 1)
                inspector.frame(width: 244)
            }
            Rectangle().fill(DS.separator).frame(height: 1)
            HStack {
                Text("\(model.items.count) capturas · arraste os chips para reordenar · ⌘S salva")
                    .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
                Spacer()
            }
            .padding(.horizontal, 16).frame(height: 27)
        }
        .background(DS.Background.content)
        .onChange(of: model.spec) { model.refresh() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Combinar \(model.items.count) capturas").font(DS.Font.headline).foregroundStyle(DS.Label.primary)
                let s = model.outputSize
                Text(verbatim: "\(model.spec.layout.rawValue) · \(Int(s.width)) × \(Int(s.height)) px")
                    .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            }
            Spacer()
            Button("Salvar", action: onSave).buttonStyle(DSButtonStyle(.primary))
        }
        .padding(.leading, 80).padding(.trailing, 16).frame(height: 49)
    }

    private var orderStrip: some View {
        HStack(spacing: 8) {
            Text("Ordem").font(DS.Font.callout.weight(.medium)).foregroundStyle(DS.Label.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { i, it in chip(i, it) }
                }
            }
            Text("⌘← ⌘→").font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
        }
        .padding(.horizontal, 16).frame(height: 41)
    }

    private func chip(_ i: Int, _ it: CombineModel.Item) -> some View {
        let on = model.selected == it.id
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.Label.tertiary)
            Image(decorative: it.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 28, height: 18).clipShape(RoundedRectangle(cornerRadius: 3))
            Text("\(i + 1) · \(it.name)").font(DS.Font.callout).foregroundStyle(DS.Label.primary).lineLimit(1).frame(maxWidth: 160)
        }
        .padding(.leading, 6).padding(.trailing, 10).frame(height: 28)
        .background(on ? AnyShapeStyle(DS.accent.opacity(0.15)) : AnyShapeStyle(DS.Fill.control), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(.clear), lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { model.selected = it.id }
        .draggable(it.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let s = ids.first, let id = UUID(uuidString: s) else { return false }
            model.move(id, before: it.id)
            return true
        }
    }

    private var stage: some View {
        GeometryReader { geo in
            ZStack {
                Rectangle().fill(DS.Background.canvas)
                if let img = model.preview {
                    let k = min((geo.size.width - 64) / CGFloat(img.width), (geo.size.height - 64) / CGFloat(img.height), 1)
                    Image(decorative: img, scale: 1).resizable().interpolation(.high)
                        .frame(width: CGFloat(img.width) * k, height: CGFloat(img.height) * k)
                        .background(Checkerboard().opacity(model.spec.background.fill == .transparent ? 1 : 0))
                }
            }
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Combinar").font(DS.Font.headline).foregroundStyle(DS.Label.primary)
                field("Layout") {
                    SegPicker(options: [(CombineSpec.Layout.side, "Linha"), (.stack, "Coluna"), (.grid, "Grade")], selection: $model.spec.layout)
                }
                slider("Espaço", value: $model.spec.spacing, range: 0...64, unit: "pt")
                field("Alinhamento") {
                    SegPicker(options: CombineSpec.Align.allCases.map { ($0, model.spec.alignTitle($0)) }, selection: $model.spec.align)
                }
                slider("Margem do fundo", value: $model.spec.padding, range: 0...120, unit: "pt")
                field("Fundo") {
                    HStack(spacing: 6) {
                        ForEach(Array(Background.presets.enumerated()), id: \.offset) { _, bg in
                            let on = bg.fill == model.spec.background.fill
                            Button { model.spec.background = bg } label: {
                                swatch(bg).frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator), lineWidth: on ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("Salvar grava na pasta de capturas e abre no editor de anotação. Fundo transparente = PNG.")
                    .font(.system(size: 10)).foregroundStyle(DS.Label.secondary)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(16)
        }
        .background(DS.Background.sidebar)
    }

    @ViewBuilder private func swatch(_ bg: Background) -> some View {
        switch bg.fill {
        case .gradient(let cs): LinearGradient(colors: cs.map { Color(cgColor: $0.cg) }, startPoint: .topLeading, endPoint: .bottomTrailing)
        case .solid(let c): Color(cgColor: c.cg)
        case .transparent: Checkerboard()
        }
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
            content()
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                Spacer()
                Text("\(Int(value.wrappedValue)) \(unit)").font(DS.Font.callout.weight(.medium)).foregroundStyle(DS.Label.primary)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range)
                .controlSize(.small).tint(DS.accent.light)
        }
    }
}

/// Xadrez de transparência.
struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 8
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(.gray.opacity(0.18)))
                }
            }
        }
    }
}
