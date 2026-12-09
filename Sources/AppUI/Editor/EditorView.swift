import Annotation
import AppKit
import DesignSystem
import SwiftUI

/// Editor de anotação (telas 05 e 06).
struct EditorView: View {
    @Bindable var model: EditorModel
    var actions: EditorActions

    var body: some View {
        VStack(spacing: 0) {
            header
            toolbar
            Rectangle().fill(DS.separator).frame(height: 1)
            HStack(spacing: 0) {
                CanvasRepresentable(model: model).background(DS.Background.canvas)
                Rectangle().fill(DS.separator).frame(width: 1)
                EditorInspector(model: model).frame(width: 244)
            }
            Rectangle().fill(DS.separator).frame(height: 1)
            statusBar
        }
        .background(DS.Background.window)
        .frame(minWidth: 900, minHeight: 560)
    }

    // MARK: Cabeçalho (título + Compartilhar, Copiar, Salvar)

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).font(DS.Font.headline).foregroundStyle(DS.Label.primary).lineLimit(1)
                Text(verbatim: subtitle).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            }
            .padding(.leading, 80)
            Spacer()
            iconButton("pin", help: "Fixar na tela (⌘P)", action: actions.pin).keyboardShortcut("p", modifiers: .command)
            iconButton("square.and.arrow.up", help: "Compartilhar", action: actions.share)
            iconButton("doc.on.doc", help: "Copiar imagem (⌘C)", action: actions.copy).keyboardShortcut("c", modifiers: .command)
            Button("Salvar", action: actions.save).buttonStyle(DSButtonStyle(.primary)).keyboardShortcut("s", modifiers: .command)
        }
        .padding(.trailing, 16).frame(height: 52)
    }

    private var subtitle: String {
        let s = model.outputSize, k = model.markup.scale
        let ext = model.fileURL?.pathExtension.uppercased() ?? "PNG"
        return "\(Int(s.width / k)) × \(Int(s.height / k)) pt · \(ext)" + (model.markup.background != nil ? " · com fundo" : "")
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(DS.Label.primary).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    // MARK: Ferramentas (tecla de uma letra; ativa = accent/soft)

    private var toolbar: some View {
        HStack(spacing: 2) {
            group([.select, .arrow, .rect, .ellipse, .line, .text, .pen, .highlighter, .counter])
            sep
            group([.pixelate, .blur, .spotlight])
            sep
            group([.crop, .background, .measure])
            sep
            Button(action: model.undo) { toolIcon("arrow.uturn.backward", active: false) }
                .buttonStyle(.plain).disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.35)
                .keyboardShortcut("z", modifiers: .command).help("Desfazer (⌘Z)")
            Button(action: model.redo) { toolIcon("arrow.uturn.forward", active: false) }
                .buttonStyle(.plain).disabled(!model.canRedo).opacity(model.canRedo ? 1 : 0.35)
                .keyboardShortcut("z", modifiers: [.command, .shift]).help("Refazer (⇧⌘Z)")
            Spacer()
            Button { model.showRulers.toggle() } label: { toolIcon("squareshape.split.2x2.dotted", active: model.showRulers) }
                .buttonStyle(.plain).keyboardShortcut("r", modifiers: .command).help("Réguas (⌘R)")
        }
        .padding(.horizontal, 12).frame(height: 40)
    }

    private var sep: some View { Rectangle().fill(DS.separator).frame(width: 1, height: 20).padding(.horizontal, 4) }

    private func group(_ tools: [Tool]) -> some View {
        ForEach(tools, id: \.self) { t in
            Button { model.tool = t } label: { toolIcon(t.symbol, active: model.tool == t) }
                .buttonStyle(.plain)
                .help("\(t.title) (\(String(t.key).uppercased()))")
        }
    }

    private func toolIcon(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.Label.primary))
            .frame(width: 28, height: 28)
            .background(active ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: DS.Radius.r6))
            .contentShape(Rectangle())
            .animation(DS.Motion.fast, value: active)
    }

    // MARK: Barra de status

    private var statusBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.magnifyingglass").font(.system(size: 11)).foregroundStyle(DS.Label.secondary)
            Text(verbatim: "\(model.zoomPercent)%").font(DS.Font.monoSmall).foregroundStyle(DS.Label.secondary)
            Text(verbatim: hint).font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
            Spacer()
        }
        .padding(.horizontal, 16).frame(height: 26)
    }

    private var hint: String {
        if model.tool == .measure {
            let n = model.guidesX.count + model.guidesY.count
            return "Medindo" + (n > 0 ? " · \(n) \(n == 1 ? "guia" : "guias")" : "") + " · a captura tem \(Int(model.markup.scale)) px por ponto"
        }
        if model.markup.background != nil {
            let s = model.outputSize
            return "Saída \(Int(s.width)) × \(Int(s.height)) px · fundo lembrado para a próxima captura"
        }
        let n = model.annotationCount
        return n == 0 ? "Escolha uma ferramenta e desenhe na imagem" : "\(n) \(n == 1 ? "anotação" : "anotações") · ⌘C copia, ⌘S salva"
    }
}

/// O que o editor pede ao app (salvar, copiar, compartilhar, fixar).
struct EditorActions {
    var save: () -> Void = {}
    var copy: () -> Void = {}
    var share: () -> Void = {}
    var pin: () -> Void = {}
}

// MARK: - Inspetor

struct EditorInspector: View {
    @Bindable var model: EditorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch model.tool {
                case .background: BackgroundPanel(model: model)
                case .crop: cropPanel
                case .measure: measurePanel
                default: stylePanel
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.Background.sidebar)
    }

    private var kindTool: Tool { model.styleTool }

    @ViewBuilder private var measurePanel: some View {
        Text("Medir").font(DS.Font.title3).foregroundStyle(DS.Label.primary)
        VStack(spacing: 10) {
            if let m = model.measure, let d = model.distances {
                measureRow("Seleção", m.width == 0 || m.height == 0 ? model.measureText(max(m.width, m.height))
                           : "\(Measure.format(m.width, unit: model.measureUnit, scale: model.markup.scale)) × \(model.measureText(m.height))")
                measureRow("Até a esquerda", model.measureText(d.left))
                measureRow("Até o topo", model.measureText(d.top))
                measureRow("Até a direita", model.measureText(d.right))
                measureRow("Até a base", model.measureText(d.bottom))
            } else {
                Text("Arraste na imagem para medir. ⇧ trava numa linha reta.")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack {
            Text("Unidade").font(DS.Font.body).foregroundStyle(DS.Label.primary)
            Spacer()
            SegPicker(options: [(Measure.Unit.px, "px"), (.pt, "pt")], selection: $model.measureUnit)
        }
        toggleRow("Réguas (⌘R)", isOn: $model.showRulers)
        if !model.guidesX.isEmpty || !model.guidesY.isEmpty {
            HStack {
                let n = model.guidesX.count + model.guidesY.count
                Text("\(n) \(n == 1 ? "guia" : "guias")").font(DS.Font.body).foregroundStyle(DS.Label.primary)
                Spacer()
                Button("Apagar") { model.guidesX = []; model.guidesY = [] }.buttonStyle(DSButtonStyle(.secondary))
            }
        }
        info("M medir · ⇧ trava o eixo · ⌥ distâncias · C copia a cor da lupa · arraste da régua para criar guia (de volta para apagar). Nada disso entra na imagem.")
    }

    private func measureRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(DS.Font.body).foregroundStyle(DS.Label.primary)
            Spacer()
            Text(verbatim: value).font(DS.Font.monoSmall).foregroundStyle(DS.Label.secondary)
        }
    }

    @ViewBuilder private var stylePanel: some View {
        Text(model.selected == nil && model.tool == .select ? "Seleção" : kindTool.title).font(DS.Font.title3).foregroundStyle(DS.Label.primary)
        if model.tool == .select && model.selected == nil {
            Text("Clique num objeto para editar. Arraste para mover; alças nas pontas e cantos; o meio da seta curva.")
                .font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            let t = kindTool
            if ![.pixelate, .blur, .spotlight].contains(t) { colorRow }
            if [.arrow, .rect, .ellipse, .line, .pen, .highlighter, .counter].contains(t) {
                slider("Espessura", value: binding(\.width), range: 1...16, unit: "pt")
            }
            if t == .arrow { arrowStyles }
            if t == .text {
                textStyles
                slider("Tamanho", value: binding(\.fontSize), range: 10...72, unit: "pt")
            }
            if t == .blur { toggleRow("Modo seguro", detail: "Cor média: o texto não dá para recuperar", isOn: binding(\.safe)) }
            if ![.pixelate, .blur, .spotlight, .highlighter].contains(t) { toggleRow("Sombra", isOn: binding(\.shadow)) }
            if t == .pixelate { info("Arraste sobre o que quer esconder. O efeito só vale na exportação; até lá dá para mover e desfazer.") }
            if t == .spotlight { info("Arraste para destacar uma área; o resto escurece.") }
            if model.selected != nil {
                HStack {
                    Button("Duplicar") { model.duplicateSelected() }.buttonStyle(DSButtonStyle(.secondary))
                    Button("Apagar") { model.deleteSelected() }.buttonStyle(DSButtonStyle(.destructive))
                }
            }
        }
        keysHint
    }

    private func binding<T>(_ kp: WritableKeyPath<ToolStyle, T>) -> Binding<T> {
        Binding(get: { model.style[keyPath: kp] }, set: { var s = model.style; s[keyPath: kp] = $0; model.setStyle(s) })
    }

    private var colorRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Cor")
            HStack(spacing: 6) {
                ForEach(RGBA.palette, id: \.self) { c in
                    let on = model.style.color == c
                    Circle().fill(Color(cgColor: c.cg)).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.white, lineWidth: on ? 2 : 0).padding(1))
                        .overlay(Circle().strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator), lineWidth: on ? 1.5 : 1))
                        .onTapGesture { var s = model.style; s.color = c; model.setStyle(s) }
                }
                Button {
                    NSColorSampler().show { picked in
                        guard let c = picked?.usingColorSpace(.sRGB) else { return }
                        Task { @MainActor in
                            var s = model.style
                            s.color = RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                            model.setStyle(s)
                        }
                    }
                } label: { Image(systemName: "eyedropper").font(.system(size: 13)).foregroundStyle(DS.Label.primary).frame(width: 22, height: 22) }
                .buttonStyle(.plain).help("Conta-gotas")
            }
        }
    }

    private var arrowStyles: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Estilo")
            HStack(spacing: 6) {
                ForEach(ArrowStyle.allCases, id: \.self) { st in
                    choice(symbol: ["arrow.up.right", "arrow.up.right", "arrow.turn.up.right", "arrow.up.left.and.arrow.down.right"][st.rawValue],
                           weight: st == .classic ? .bold : .regular, on: model.style.arrowStyle == st) {
                        var s = model.style; s.arrowStyle = st; model.setStyle(s)
                    }
                    .help(["Clássica", "Aberta", "Curva", "Dupla"][st.rawValue])
                }
            }
        }
    }

    private var textStyles: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Estilo")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 6), count: 4), alignment: .leading, spacing: 6) {
                ForEach(TextStyle.allCases, id: \.self) { st in
                    let on = model.style.textStyle == st
                    Button { var s = model.style; s.textStyle = st; model.setStyle(s) } label: {
                        TextStyleSwatch(style: st, color: model.style.color)
                            .frame(width: 48, height: 30)
                            .background(on ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(DS.Background.window), in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.r6).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator)))
                    }
                    .buttonStyle(.plain).help(st.title)
                }
            }
        }
    }

    private func choice(symbol: String, weight: Font.Weight = .regular, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: weight)).foregroundStyle(DS.Label.primary)
                .frame(width: 46, height: 30)
                .background(on ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(DS.Background.window), in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.r6).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator)))
        }
        .buttonStyle(.plain)
    }

    private var cropPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recortar").font(DS.Font.title3).foregroundStyle(DS.Label.primary)
            info("Arraste na imagem para escolher a área; puxe os cantos para ajustar. Return aplica, Esc cancela.")
            if let c = model.cropDraft { Text(verbatim: "\(Int(c.width)) × \(Int(c.height)) px").font(DS.Font.mono).foregroundStyle(DS.Label.secondary) }
            HStack {
                Button("Aplicar") { model.applyCrop() }.buttonStyle(DSButtonStyle(.primary))
                Button("Cancelar") { model.tool = .select }.buttonStyle(DSButtonStyle(.secondary))
            }
            if model.markup.crop != nil { Button("Remover recorte") { model.removeCrop(); model.tool = .select }.buttonStyle(DSButtonStyle(.plain)) }
        }
    }

    private var keysHint: some View {
        Text("V seleção · A seta · R retângulo · E elipse · L linha · T texto · P lápis · H marca-texto · N contador · X pixelar · U desfocar · S spotlight · C recortar · B fundo · ⇧ arrastar = 45°")
            .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct TextStyleSwatch: View {
    let style: TextStyle
    let color: RGBA
    var body: some View {
        let c = Color(cgColor: color.cg)
        let on = Color(cgColor: color.contrasting.cg)
        switch style {
        case .solid: Text("Aa").font(.system(size: 11, weight: .bold)).foregroundStyle(on).padding(.horizontal, 5).padding(.vertical, 1).background(c, in: RoundedRectangle(cornerRadius: 4))
        case .light: Text("Aa").font(.system(size: 11, weight: .bold)).foregroundStyle(c).padding(.horizontal, 5).padding(.vertical, 1).background(.white, in: RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(c))
        case .outline: Text("Aa").font(.system(size: 13, weight: .heavy)).foregroundStyle(c).shadow(color: .white, radius: 0.5).shadow(color: .white, radius: 0.5)
        case .shadow: Text("Aa").font(.system(size: 13, weight: .bold)).foregroundStyle(c).shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        case .plain: Text("Aa").font(.system(size: 13, weight: .bold)).foregroundStyle(c)
        case .bubble: Image(systemName: "bubble.left.fill").font(.system(size: 15)).foregroundStyle(c)
        case .mono: Text("{ }").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(c).padding(.horizontal, 4).background(Color(hex: 0x1D1D1F), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

// MARK: - Painel de Fundo (tela 06)

struct BackgroundPanel: View {
    @Bindable var model: EditorModel
    @State private var custom: [Background] = BackgroundPanel.loadCustom()

    var body: some View {
        let bg = model.markup.background
        Text("Fundo").font(DS.Font.title3).foregroundStyle(DS.Label.primary)
        VStack(alignment: .leading, spacing: 8) {
            label("Predefinições")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array((Background.presets + custom).enumerated()), id: \.offset) { i, p in
                    let on = bg.map { $0.fill == p.fill } ?? false
                    BackgroundSwatch(fill: p.fill)
                        .frame(width: 48, height: 34)
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r6).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator), lineWidth: on ? 2 : 1))
                        .onTapGesture {
                            if var cur = bg { cur.fill = p.fill; if i >= Background.presets.count { cur = p }; model.setBackground(cur) } else { model.setBackground(p) }
                        }
                        .contextMenu {
                            if i >= Background.presets.count {
                                Button("Excluir predefinição", role: .destructive) { custom.remove(at: i - Background.presets.count); Self.saveCustom(custom) }
                            }
                        }
                }
                Button { if let bg { custom.append(bg); Self.saveCustom(custom) } } label: {
                    Image(systemName: "plus").foregroundStyle(DS.Label.secondary).frame(width: 48, height: 34)
                        .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                }
                .buttonStyle(.plain).help("Salvar a combinação atual")
            }
        }
        if bg != nil {
            VStack(alignment: .leading, spacing: 8) {
                label("Proporção")
                Picker("Proporção", selection: Binding(get: { model.markup.background?.aspect ?? .auto }, set: { v in model.updateBackground { $0.aspect = v } })) {
                    ForEach(Background.Aspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            slider("Margem", value: bgBinding(\.padding), range: 0...200, unit: "pt")
            slider("Cantos", value: bgBinding(\.corner), range: 0...40, unit: "pt")
            slider("Sombra", value: Binding(get: { (model.markup.background?.shadow ?? 0) * 100 }, set: { v in model.updateBackground { $0.shadow = v / 100 } }),
                   range: 0...100, unit: "%")
            HStack {
                label("Alinhamento")
                Spacer()
                VStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { y in
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { x in
                                let on = bg?.alignX == x && bg?.alignY == y
                                Circle().fill(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.Label.tertiary)).frame(width: on ? 8 : 5, height: on ? 8 : 5)
                                    .frame(width: 12, height: 12).contentShape(Rectangle())
                                    .onTapGesture { model.updateBackground { $0.alignX = x; $0.alignY = y } }
                            }
                        }
                    }
                }
                .padding(6).background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
            }
            toggleRow("Equilíbrio automático", detail: "Centraliza sem contar a sombra da janela",
                      isOn: Binding(get: { model.markup.background?.balance ?? true }, set: { v in model.updateBackground { $0.balance = v } }))
            HStack {
                Button("Salvar como predefinição") { if let bg { custom.append(bg); Self.saveCustom(custom) } }.buttonStyle(DSButtonStyle(.secondary))
            }
            Button("Remover fundo") { model.setBackground(nil); model.tool = .select }.buttonStyle(DSButtonStyle(.plain))
        }
    }

    private func bgBinding(_ kp: WritableKeyPath<Background, Double>) -> Binding<Double> {
        Binding(get: { model.markup.background?[keyPath: kp] ?? 0 }, set: { v in model.updateBackground { $0[keyPath: kp] = v.rounded() } })
    }

    static func loadCustom() -> [Background] {
        UserDefaults.standard.data(forKey: "editorCustomBackgrounds").flatMap { try? JSONDecoder().decode([Background].self, from: $0) } ?? []
    }

    static func saveCustom(_ list: [Background]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "editorCustomBackgrounds")
    }
}

struct BackgroundSwatch: View {
    let fill: Background.Fill
    var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.r6).fill(style)
    }
    private var style: AnyShapeStyle {
        switch fill {
        case .gradient(let cs): AnyShapeStyle(LinearGradient(colors: cs.map { Color(cgColor: $0.cg) }, startPoint: .topLeading, endPoint: .bottomTrailing))
        case .solid(let c): AnyShapeStyle(Color(cgColor: c.cg))
        case .transparent: AnyShapeStyle(ImagePaint(image: Image(systemName: "checkerboard.rectangle"), scale: 0.4))
        }
    }
}

// MARK: - Peças do inspetor

@MainActor private func label(_ t: String) -> some View { Text(t).font(DS.Font.callout).foregroundStyle(DS.Label.secondary) }

@MainActor private func info(_ t: String) -> some View {
    Text(t).font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)
}

@MainActor private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack {
            label(title)
            Spacer()
            Text(verbatim: "\(Int(value.wrappedValue.rounded()))\(unit == "%" ? "%" : " \(unit)")").font(DS.Font.monoSmall).foregroundStyle(DS.Label.primary)
        }
        Slider(value: value, in: range).tint(DS.accent).controlSize(.small)
    }
}

@MainActor private func toggleRow(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
    HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(DS.Font.body).foregroundStyle(DS.Label.primary)
            if let detail { Text(detail).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary) }
        }
        Spacer()
        DSToggle(title, isOn: isOn)
    }
}
