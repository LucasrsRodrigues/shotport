import AppKit
import DesignSystem
import SwiftUI

/// Janela do Histórico (tela 10): filtros à esquerda, busca e grade por dia.
struct HistoryView: View {
    let store: HistoryStore
    let prefs: Preferences
    /// Imagens abrem no editor; vídeo e GIF no app padrão.
    var onOpenItem: (HistoryItem) -> Void = { _ in }
    /// Combinar (tela 15): duas ou mais imagens selecionadas, na ordem em que aparecem.
    var onCombine: ([HistoryItem]) -> Void = { _ in }
    private func onOpen(_ i: HistoryItem) { onOpenItem(i) }
    @State var filter: HistoryFilter = .all
    @State private var query = ""
    @State var selection: Set<UUID> = []
    @State private var confirmClear = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 218)
            Rectangle().fill(DS.separator).frame(width: 1)
            content
        }
        .frame(minWidth: 900, minHeight: 560)
        .background(DS.Background.content)
    }

    // MARK: Barra lateral

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            header("Biblioteca").padding(.top, 44)
            row(.all, "clock", color: DS.accent)
            row(.images, "photo")
            row(.videos, "video")
            row(.gifs, "square.stack")
            row(.pinned, "pin")
            row(.annotated, "pencil")
            if !store.apps.isEmpty {
                header("Apps").padding(.top, 14)
                ForEach(store.apps.prefix(8), id: \.name) { a in row(.app(a.name), "app.dashed") }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                Text(prefs.historyRetentionDays == 0 ? "Guardando sempre" : "Guardando \(Self.days(prefs.historyRetentionDays))")
                    .font(DS.Font.callout.weight(.medium)).foregroundStyle(DS.Label.primary)
                Text("\(ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file)) · só neste Mac")
                    .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
            .contextMenu { Button("Limpar histórico…", role: .destructive) { confirmClear = true } }
            .confirmationDialog("Limpar todo o histórico?", isPresented: $confirmClear) {
                Button("Limpar", role: .destructive) { store.clear(); selection = [] }
            } message: { Text("As cópias do histórico vão para o Lixo. Os arquivos na sua pasta de capturas continuam lá.") }
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        .background(DS.Background.sidebar)
    }

    static func days(_ d: Int) -> String {
        switch d { case 1: "1 dia"; case 7: "1 semana"; case 365: "1 ano"; default: "\(d) dias" }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary).padding(.horizontal, 8).padding(.bottom, 2)
    }

    private func row(_ f: HistoryFilter, _ symbol: String, color: DSColor? = nil) -> some View {
        Button { withAnimation(DS.Motion.fast) { filter = f; selection = [] } } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12)).frame(width: 16)
                    .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(DS.Label.secondary))
                Text(f.title).font(DS.Font.body).foregroundStyle(DS.Label.primary).lineLimit(1)
                Spacer()
                Text("\(store.count(f))").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary).monospacedDigit()
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(filter == f ? AnyShapeStyle(DS.Fill.pressed) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: DS.Radius.r6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Conteúdo

    private var content: some View {
        let list = store.results(filter, query: query)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(filter.title).font(DS.Font.title2).foregroundStyle(DS.Label.primary)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(DS.Label.tertiary)
                    TextField("Buscar nas capturas…", text: $query).textFieldStyle(.plain).font(DS.Font.body)
                }
                .padding(.horizontal, 8).frame(width: 260, height: 26)
                .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                Spacer()
                if selectedImages.count >= 2 {
                    Button { combineSelected() } label: { Label("Combinar \(selectedImages.count)", systemImage: "square.split.2x1") }
                        .buttonStyle(DSButtonStyle(.secondary))
                        .help("Combinar as capturas selecionadas (⌘J)")
                        .transition(.opacity)
                }
                Image(systemName: "square.grid.2x2").foregroundStyle(DS.Label.secondary)
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)
            if list.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(HistoryStore.sections(list), id: \.title) { section in
                            Text(section.title).font(DS.Font.headline).foregroundStyle(DS.Label.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 230), spacing: 20, alignment: .top)], alignment: .leading, spacing: 20) {
                                ForEach(section.items) { i in card(i) }
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                    .animation(DS.Motion.fast, value: filter)
                }
                .onTapGesture { selection = [] }
            }
        }
        .onKeyPress(.delete) { deleteSelected(); return .handled }
        .onKeyPress(keys: ["j"]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            combineSelected(); return .handled
        }
        .onKeyPress(.space) {
            let urls = store.items.filter { selection.contains($0.id) }.map { store.fileURL($0) }
            if !urls.isEmpty { QuickLook.shared.toggle(urls) }
            return .handled
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34)).foregroundStyle(DS.Label.tertiary)
            Text(query.isEmpty ? "Nenhuma captura aqui ainda" : "Nada encontrado para “\(query)”").font(DS.Font.title3).foregroundStyle(DS.Label.primary)
            Text(query.isEmpty ? "As capturas aparecem aqui e ficam guardadas só neste Mac." : "A busca olha o nome do arquivo e o app.")
                .font(DS.Font.body).foregroundStyle(DS.Label.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func card(_ i: HistoryItem) -> some View {
        HistoryCard(item: i, thumb: NSImage(contentsOf: store.thumbURL(i)), selected: selection.contains(i.id),
                    actions: HistoryCard.Actions(
                        copy: { CaptureService.copy(image: nil, url: store.fileURL(i)); Toast.show("Copiado para a área de transferência") },
                        open: { onOpen(i) },
                        finder: {
                            let saved = i.savedPath.map { URL(fileURLWithPath: $0) }
                            let url = saved.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? store.fileURL(i)
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        },
                        delete: { store.delete([i.id]); selection.remove(i.id); Toast.show("Movido para o Lixo", symbol: "trash.fill") },
                        pin: { store.togglePin(i.id) }),
                    fileURL: store.fileURL(i))
            .onTapGesture(count: 2) { onOpen(i) }
            .contextMenu {
                if selectedImages.count >= 2, selection.contains(i.id) {
                    Button("Combinar \(selectedImages.count) capturas") { combineSelected() }
                } else if i.kind == .image {
                    Text("Selecione 2 ou mais com ⌘ clique para combinar")
                }
            }
            .simultaneousGesture(TapGesture().onEnded {
                if NSEvent.modifierFlags.contains(.command) {
                    if selection.contains(i.id) { selection.remove(i.id) } else { selection.insert(i.id) }
                } else { selection = [i.id] }
            })
    }

    /// Imagens selecionadas na ordem do histórico (as mais antigas primeiro, como foram capturadas).
    private var selectedImages: [HistoryItem] {
        store.items.filter { selection.contains($0.id) && $0.kind == .image }.sorted { $0.date < $1.date }
    }

    private func combineSelected() {
        let list = selectedImages
        guard list.count >= 2 else { NSSound.beep(); return }
        onCombine(Array(list.prefix(12)))
        if list.count > 12 { Toast.show("Combinando as 12 primeiras", symbol: "info.circle.fill", style: .info) }
    }

    private func deleteSelected() {
        guard !selection.isEmpty else { return }
        let n = selection.count
        store.delete(selection)
        selection = []
        Toast.show(n == 1 ? "Movido para o Lixo" : "\(n) capturas movidas para o Lixo", symbol: "trash.fill")
    }
}

struct HistoryCard: View {
    struct Actions { var copy, open, finder, delete, pin: () -> Void }
    let item: HistoryItem
    let thumb: NSImage?
    let selected: Bool
    let actions: Actions
    let fileURL: URL
    var forceHover = false
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let thumb { Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill) }
                    else { Rectangle().fill(DS.Fill.control) }
                }
                .frame(height: 124).frame(maxWidth: .infinity).clipped()
                Text(item.badge).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .padding(6)
                if item.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(4).background(.black.opacity(0.6), in: Circle())
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(6)
                }
                if item.kind != .image {
                    Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(.black.opacity(0.55), in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if hover || forceHover {
                    HStack(spacing: 2) {
                        action("doc.on.doc", "Copiar", actions.copy)
                        action("arrow.up.forward.square", "Abrir", actions.open)
                        action("folder", "Mostrar no Finder", actions.finder)
                        action(item.pinned ? "pin.slash" : "pin", item.pinned ? "Desafixar" : "Fixar", actions.pin)
                        action("trash", "Mover para o Lixo", actions.delete)
                    }
                    .padding(3)
                    .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
                    .transition(.opacity)
                }
            }
            .frame(height: 124)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.r8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.r8, style: .continuous)
                .strokeBorder(selected ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.separator), lineWidth: selected ? 3 : 1))
            .onDrag { NSItemProvider(contentsOf: fileURL) ?? NSItemProvider() }
            Text(item.name + (item.kind == .gif ? ".gif" : "")).font(DS.Font.callout.weight(.medium)).foregroundStyle(DS.Label.primary).lineLimit(1).truncationMode(.middle)
            Text(verbatim: "\(item.width) × \(item.height) · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))")
                .font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
        }
        .onHover { h in withAnimation(DS.Motion.fast) { hover = h } }
        .contentShape(Rectangle())
    }

    private func action(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(DS.Label.primary).frame(width: 24, height: 22)
        }
        .buttonStyle(.plain).help(help)
    }
}
