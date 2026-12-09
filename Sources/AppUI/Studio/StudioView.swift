import Annotation
import AppKit
import AVFoundation
import DesignSystem
import Studio
import SwiftUI

/// Studio (tela 09): cabeçalho com formato e exportar, prévia, inspetor e linha do tempo.
struct StudioView: View {
    @Bindable var model: StudioModel
    var onExport: () -> Void = {}
    /// Só para o snapshot (o AVPlayerLayer não aparece numa imagem gerada).
    var stillPreview: CGImage?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DS.separator)
            HStack(spacing: 0) {
                Group {
                    if let stillPreview {
                        Image(decorative: stillPreview, scale: 1).resizable().aspectRatio(contentMode: .fit).padding(24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        StudioPreview(player: model.player)
                    }
                }
                .background(DS.Background.canvas)
                Divider().overlay(DS.separator)
                StudioInspector(model: model).frame(width: 288)
            }
            Divider().overlay(DS.separator)
            StudioTimeline(model: model).frame(height: 189)
        }
        .background(DS.Background.window)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: model.title).font(DS.Font.headline).foregroundStyle(DS.Label.primary).lineLimit(1)
                Text(verbatim: model.subtitle).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            }
            .padding(.leading, 80)        // semáforo
            Spacer()
            SegPicker(options: StudioProject.Format.allCases.map { ($0, $0.title) }, selection: $model.project.format)
            SegPicker(options: [(StudioProject.Output.mp4, "MP4"), (.gif, "GIF")], selection: $model.project.output)
            Button(model.exporting.map { "Exportando \(Int($0 * 100))%" } ?? "Exportar…", action: onExport)
                .buttonStyle(DSButtonStyle(.primary)).disabled(model.exporting != nil)
                .keyboardShortcut("e", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(height: 49)
    }
}

/// Controle segmentado em pílula (Paisagem · Quadrado · Vertical).
struct SegPicker<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { withAnimation(.easeInOut(duration: 0.3)) { selection = value } } label: {
                    Text(title).font(.system(size: 12, weight: on ? .medium : .regular))
                        .foregroundStyle(on ? DS.Label.primary : DS.Label.secondary)
                        .padding(.horizontal, 10).frame(height: 21)
                        .background(on ? AnyShapeStyle(DS.Background.elevated) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
                        .shadow(color: .black.opacity(on ? 0.08 : 0), radius: 1, y: 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct StudioPreview: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerLayerView { PlayerLayerView(player: player) }
    func updateNSView(_ v: PlayerLayerView, context: Context) {}

    final class PlayerLayerView: NSView {
        private let playerLayer: AVPlayerLayer
        init(player: AVPlayer) {
            playerLayer = AVPlayerLayer(player: player)
            super.init(frame: .zero)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            playerLayer.frame = bounds.insetBy(dx: 24, dy: 24)
            CATransaction.commit()
        }
    }
}

// MARK: - Inspetor (Fundo · Cursor · Zoom · Câmera)

struct StudioInspector: View {
    @Bindable var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SegPicker(options: StudioModel.Tab.allCases.map { ($0, $0.rawValue) }, selection: $model.tab)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch model.tab {
                    case .background: background
                    case .cursor: cursor
                    case .zoom: zoom
                    case .camera: camera
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
        .background(DS.Background.sidebar)
    }

    // Fundo
    @ViewBuilder private var background: some View {
        label("Predefinições")
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 6), count: 4), spacing: 6) {
            ForEach(Array(Background.presets.enumerated()), id: \.offset) { _, p in
                let on = model.project.background.fill == p.fill
                BackgroundSwatch(fill: p.fill).frame(width: 56, height: 38)
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.r6).strokeBorder(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator), lineWidth: on ? 2 : 1))
                    .onTapGesture { model.project.background.fill = p.fill }
            }
        }
        slider("Margem", value: $model.project.padding, range: 0...0.2, text: "\(Int(model.project.padding * 100)) %")
        slider("Cantos", value: $model.project.background.corner, range: 0...40, text: "\(Int(model.project.background.corner)) pt")
        slider("Sombra", value: $model.project.background.shadow, range: 0...1, text: "\(Int(model.project.background.shadow * 100)) %")
        note("Sem margem o vídeo ocupa o quadro todo (cantos e sombra somem).")
    }

    // Cursor
    @ViewBuilder private var cursor: some View {
        row("Destacar cliques") {
            DSToggle("Cliques", isOn: $model.project.showClicks).disabled(!model.hasTelemetry)
        }
        note(model.hasTelemetry
             ? "O cursor foi gravado junto com o vídeo. Os anéis vêm dos cliques registrados na gravação e acompanham o zoom."
             : "Esta gravação não tem os cliques registrados (foi feita antes da Onda 7 ou é de outro app).")
    }

    // Zoom
    @ViewBuilder private var zoom: some View {
        row("Zoom automático") {
            DSToggle("Zoom automático", isOn: Binding(get: { model.project.autoZoom }, set: { model.setAutoZoom($0) })).disabled(!model.hasTelemetry)
        }
        slider("Intensidade", value: Binding(get: { model.project.intensity }, set: { model.setIntensity($0) }), range: 1.2...3,
               text: String(format: "%.1f×", model.project.intensity).replacingOccurrences(of: ".", with: ","))
        slider("Suavidade", value: $model.project.smoothness, range: 0...1,
               text: model.project.smoothness < 0.34 ? "Rápida" : model.project.smoothness < 0.67 ? "Média" : "Suave")
        row("Seguir o cursor durante o zoom") { DSToggle("Seguir", isOn: $model.project.followCursor).disabled(!model.hasTelemetry) }
        label("Segmentos (\(model.project.zooms.count))")
        VStack(spacing: 4) {
            ForEach(model.project.zooms) { z in
                let on = model.selectedZoom == z.id
                HStack(spacing: 8) {
                    Image(systemName: "plus.magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.accent)
                    Text(verbatim: "\(clock(z.start)) – \(clock(z.end))").font(DS.Font.monoSmall).foregroundStyle(DS.Label.primary)
                    Spacer()
                    Text(verbatim: String(format: "%.1f× · %@", z.scale, z.manual ? "manual" : "auto").replacingOccurrences(of: ".", with: ","))
                        .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(on ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(DS.Background.elevated), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { model.selectedZoom = z.id; model.selectedPiece = nil; model.pause(); model.seek(z.start) }
            }
        }
        Button { model.addZoom() } label: {
            Text("+ Adicionar zoom (Z)").font(DS.Font.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).frame(height: 26).background(DS.Fill.control, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        if !model.hasTelemetry { note("Sem cliques registrados: adicione zooms à mão com Z.") }
    }

    // Câmera
    @ViewBuilder private var camera: some View {
        note("A câmera entra no vídeo durante a gravação (Ajustes › Gravação › Câmera e efeitos), com formato, canto e modo apresentação escolhidos ao vivo. Aqui ela acompanha o fundo, o formato e o zoom junto com o resto do vídeo.")
    }

    private func clock(_ t: Double) -> String { String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60) }

    private func label(_ s: String) -> some View { Text(s).font(DS.Font.callout).foregroundStyle(DS.Label.secondary) }
    private func note(_ s: String) -> some View { Text(s).font(DS.Font.callout).foregroundStyle(DS.Label.tertiary).fixedSize(horizontal: false, vertical: true) }
    private func row<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(title).font(DS.Font.body).foregroundStyle(DS.Label.primary); Spacer(); c() }
    }
    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { label(title); Spacer(); Text(verbatim: text).font(DS.Font.monoSmall).foregroundStyle(DS.Label.primary) }
            Slider(value: value, in: range, onEditingChanged: { editing in editing ? model.beginGesture() : model.endGesture() })
                .tint(DS.accent).controlSize(.small)
        }
    }
}

// MARK: - Linha do tempo (tela 09 itens 4–6)

struct StudioTimeline: View {
    @Bindable var model: StudioModel
    @State private var editingZoom: UUID?

    var body: some View {
        VStack(spacing: 8) {
            transport
            GeometryReader { geo in
                let fit = max(1, (geo.size.width) / max(model.project.duration, 0.1))
                let pps = max(fit, model.pxPerSecond)
                ScrollView(.horizontal, showsIndicators: pps > fit) {
                    lanes(pps: pps).frame(width: max(geo.size.width, model.project.duration * pps), height: geo.size.height, alignment: .topLeading)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 12)
        .background(DS.Background.window)
    }

    private var transport: some View {
        HStack(spacing: 6) {
            icon(model.playing ? "pause.fill" : "play.fill", "Tocar/pausar (Espaço)") { model.togglePlay() }
            Text(verbatim: "\(fmt(model.project.outputTime(model.time) ?? 0)) / \(fmt(model.project.keptDuration))")
                .font(DS.Font.mono).foregroundStyle(DS.Label.primary).monospacedDigit().padding(.horizontal, 6)
            icon("scissors", "Dividir no playhead (S)") { model.split() }.padding(.leading, 20)
            icon("arrow.uturn.backward", "Desfazer (⌘Z)") { model.undo() }.disabled(!model.canUndo)
            icon("arrow.uturn.forward", "Refazer (⇧⌘Z)") { model.redo() }.disabled(!model.canRedo)
            icon("minus", "Afastar a linha do tempo") { model.pxPerSecond = max(0, model.pxPerSecond / 1.5) }
            icon("plus", "Aproximar a linha do tempo") { model.pxPerSecond = max(model.pxPerSecond * 1.5, 60) }
            Spacer()
            Text("S divide · ⌫ corta/recupera · Z zoom · J K L · ← →").font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
        }
        .frame(height: 28)
    }

    private func lanes(pps: CGFloat) -> some View {
        let p = model.project
        return ZStack(alignment: .topLeading) {
            // Régua
            Canvas { ctx, size in
                let step: Double = pps > 60 ? 1 : pps > 25 ? 2 : 5
                var t = 0.0
                while t <= p.duration {
                    let x = t * pps
                    ctx.draw(Text(verbatim: fmtShort(t)).font(.system(size: 10, design: .monospaced)).foregroundStyle(DS.Label.tertiary),
                             at: CGPoint(x: x + 2, y: 6), anchor: .leading)
                    t += step
                }
            }
            .frame(height: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in model.pause(); model.seek(v.location.x / pps) })

            // Clipe (trechos entre divisões; cortados em vermelho)
            ForEach(p.pieces, id: \.self) { piece in pieceView(piece, pps: pps) }

            // Zoom
            ForEach(p.zooms) { z in
                ZoomBlock(model: model, zoom: z, pps: pps, editing: Binding(get: { editingZoom == z.id }, set: { editingZoom = $0 ? z.id : nil }))
                    .offset(x: z.start * pps, y: 64)
            }

            // Onda do áudio
            Canvas { ctx, size in
                guard !model.waveform.isEmpty else { return }
                let n = model.waveform.count
                let bw = size.width / CGFloat(n)
                for (i, v) in model.waveform.enumerated() where i % 2 == 0 {
                    let h = max(2, CGFloat(v) * size.height)
                    ctx.fill(Path(roundedRect: CGRect(x: CGFloat(i) * bw, y: (size.height - h) / 2, width: max(1, bw * 1.2), height: h), cornerRadius: 1),
                             with: .style(DS.Label.tertiary.opacity(0.6)))
                }
            }
            .frame(width: p.duration * pps, height: 28)
            .background(DS.Fill.control.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
            .offset(y: 98)

            // Playhead
            Rectangle().fill(DS.Status.rec).frame(width: 2).frame(maxHeight: .infinity)
                .overlay(alignment: .top) { Circle().fill(DS.Status.rec).frame(width: 10, height: 10).offset(y: -4) }
                .offset(x: model.time * pps - 1)
                .allowsHitTesting(false)
        }
    }

    private func pieceView(_ piece: StudioProject.Range, pps: CGFloat) -> some View {
        let cut = model.project.isCut(piece)
        let sel = model.selectedPiece == piece
        return HStack(spacing: 5) {
            Image(systemName: cut ? "scissors" : "play.fill").font(.system(size: 9, weight: .bold))
            Text(cut ? "Cortado" : "Clipe").font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(cut ? AnyShapeStyle(.white) : AnyShapeStyle(DS.Label.primary))
        .padding(.horizontal, 8)
        .frame(width: max(2, CGFloat(piece.length) * pps - 2), height: 36, alignment: .leading)
        .background(cut ? AnyShapeStyle(DS.Status.rec) : AnyShapeStyle(DS.Fill.control), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? AnyShapeStyle(DS.accent) : AnyShapeStyle(.clear), lineWidth: 2))
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.toggleCut(piece) }
        .onTapGesture { model.selectedPiece = piece; model.selectedZoom = nil; model.pause(); model.seek(piece.start) }
        .help("Clique seleciona; duplo clique ou ⌫ corta/recupera")
        .offset(x: CGFloat(piece.start) * pps + 1, y: 20)
    }

    private func icon(_ s: String, _ help: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: s).font(.system(size: 13, weight: .medium)).foregroundStyle(DS.Label.primary)
                .frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func fmt(_ t: Double) -> String { String(format: "%02d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }
    private func fmtShort(_ t: Double) -> String { String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60) }
}

/// Faixa âmbar: arrastar o meio move, as bordas esticam; duplo clique edita a intensidade.
struct ZoomBlock: View {
    let model: StudioModel
    let zoom: StudioProject.Zoom
    let pps: CGFloat
    @Binding var editing: Bool
    @State private var origin: StudioProject.Zoom?

    var body: some View {
        let w = max(12, (zoom.end - zoom.start) * pps)
        let sel = model.selectedZoom == zoom.id
        HStack(spacing: 4) {
            Image(systemName: "plus.magnifyingglass").font(.system(size: 9, weight: .bold))
            // Estreito: só a intensidade (sem "Zoom…" cortado).
            Text(verbatim: String(format: w > 90 ? "Zoom %.1f×" : "%.1f×", zoom.scale).replacingOccurrences(of: ".", with: ","))
                .font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(width: w, height: 26, alignment: .leading)
        .background(DS.accent.opacity(zoom.manual ? 1 : 0.85), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? AnyShapeStyle(DS.Label.primary) : AnyShapeStyle(.clear), lineWidth: 1.5))
        .overlay(alignment: .leading) { handle { z, dt in z.start = origin!.start + dt } }
        .overlay(alignment: .trailing) { handle { z, dt in z.end = origin!.end + dt } }
        .clipped()
        .contentShape(Rectangle())
        .gesture(drag { z, dt in
            let len = origin!.end - origin!.start
            z.start = min(max(0, origin!.start + dt), model.project.duration - len)
            z.end = z.start + len
        })
        .onTapGesture(count: 2) { editing = true }
        .onTapGesture { model.selectedZoom = zoom.id; model.selectedPiece = nil }
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Intensidade").font(DS.Font.headline)
                Slider(value: Binding(get: { zoom.scale }, set: { v in model.updateZoom(zoom.id) { $0.scale = v } }), in: 1.2...4,
                       onEditingChanged: { $0 ? model.beginGesture() : model.endGesture() })
                    .tint(DS.accent).frame(width: 180)
                Text(verbatim: String(format: "%.1f×", zoom.scale).replacingOccurrences(of: ".", with: ",")).font(DS.Font.mono)
            }
            .padding(14)
        }
    }

    private func drag(_ apply: @escaping (inout StudioProject.Zoom, Double) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                if origin == nil { origin = zoom; model.beginGesture(); model.selectedZoom = zoom.id }
                model.updateZoom(zoom.id) { apply(&$0, v.translation.width / pps) }
            }
            .onEnded { _ in origin = nil; model.endGesture() }
    }

    private func handle(_ apply: @escaping (inout StudioProject.Zoom, Double) -> Void) -> some View {
        Rectangle().fill(.white.opacity(0.001)).frame(width: 8)
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(drag(apply))
    }
}
