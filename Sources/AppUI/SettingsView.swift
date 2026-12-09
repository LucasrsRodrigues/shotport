import AppKit
import DesignSystem
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

/// Ajustes (tela 11): barra lateral com 8 seções; tudo aplica na hora.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general = "Geral", capture = "Captura", quickAccess = "Quick Access", recording = "Gravação"
    case annotation = "Anotação", shortcuts = "Atalhos", cloud = "Nuvem", advanced = "Avançado"
    public var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .capture: "rectangle.dashed"
        case .quickAccess: "photo.on.rectangle"
        case .recording: "record.circle"
        case .annotation: "pencil"
        case .shortcuts: "keyboard"
        case .cloud: "icloud.fill"
        case .advanced: "slider.horizontal.3"
        }
    }

    var color: Color {
        switch self {
        case .general, .shortcuts, .advanced: Color(hex: 0x8E8E93)
        case .capture: Color(hex: 0xD97706)
        case .quickAccess: Color(hex: 0x0A84FF)
        case .recording: Color(hex: 0xFF3B30)
        case .annotation: Color(hex: 0xAF52DE)
        case .cloud: Color(hex: 0x14B8A6)
        }
    }
}

struct SettingsView: View {
    @Bindable var prefs: Preferences
    let app: AppController?
    @State var section: SettingsSection

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(DS.separator).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(section.rawValue).font(DS.Font.title2).foregroundStyle(DS.Label.primary)
                    content
                }
                .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DS.Background.window)
        }
        .frame(width: 780, height: 540)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases) { s in
                Button { section = s } label: {
                    HStack(spacing: 8) {
                        IconTile(s.symbol, color: s.color)
                        Text(s.rawValue).font(DS.Font.body).foregroundStyle(DS.Label.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(section == s ? AnyShapeStyle(DS.Fill.pressed) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 10).padding(.top, 44)
        .frame(width: 200)
        .background(DS.Background.sidebar)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .general: general
        case .capture: capture
        case .quickAccess: quickAccess
        case .recording: recording
        case .annotation: comingSoon("As cores, espessuras e ferramentas padrão chegam com o editor de anotação (Onda 3).")
        case .shortcuts: shortcuts
        case .cloud: comingSoon("Sem nuvem no MVP. Links compartilháveis (S3/R2 ou pasta sincronizada) ficam para depois.")
        case .advanced: advanced
        }
    }

    // MARK: Seções

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            FormGroup("Inicialização") {
                FormRow("Abrir ao iniciar sessão") {
                    DSToggle("Abrir ao iniciar sessão", isOn: Binding(get: { prefs.launchAtLogin }, set: { v in
                        prefs.launchAtLogin = v
                        try? v ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    }))
                }
                FormRow("Mostrar ícone no Dock", detail: "Sem ícone, o Shotport fica só na barra de menu", last: true) {
                    DSToggle("Dock", isOn: Binding(get: { prefs.showDockIcon }, set: { prefs.showDockIcon = $0; app?.updateActivationPolicy() }))
                }
            }
            FormGroup("Mesa") {
                FormRow("Esconder ícones da mesa ao capturar", detail: "Liga só durante a captura ou gravação", last: true) {
                    DSToggle("Esconder ícones", isOn: $prefs.hideDesktopIconsWhileCapturing)
                }
            }
        }
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 18) {
            FormGroup("Ao capturar") {
                FormRow("Mostrar Quick Access", detail: "Miniatura flutuante após cada captura") { DSToggle("Quick Access", isOn: $prefs.showQuickAccess) }
                FormRow("Copiar para a área de transferência", detail: "Além de mostrar a miniatura") { DSToggle("Copiar", isOn: $prefs.copyToClipboard) }
                FormRow("Som do obturador") { DSToggle("Som", isOn: $prefs.shutterSound) }
                FormRow("Congelar a tela ao selecionar", detail: "Útil para menus e animações", last: true) { DSToggle("Congelar", isOn: $prefs.freezeScreen) }
            }
            FormGroup("Arquivo") {
                FormRow("Salvar em", detail: "Pasta padrão das capturas") { folderMenu }
                FormRow("Formato", detail: "Vídeo e GIF ficam em Gravação") {
                    Picker("Formato", selection: $prefs.imageFormat) { ForEach(Preferences.ImageFormat.allCases, id: \.self) { Text($0.rawValue) } }
                        .labelsHidden().fixedSize()
                }
                FormRow("Nome do arquivo", detail: fileNameDetail, last: true) {
                    TextField("Nome", text: $prefs.fileNameTemplate)
                        .textFieldStyle(.roundedBorder).frame(width: 230)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(fileNameProblem == nil ? .clear : DS.Status.warning.light, lineWidth: 1.5))
                }
            }
            FormGroup("Atalho") {
                FormRow("Capturar área", detail: "Espaço alterna para janela", last: true) { KeyboardShortcuts.Recorder(for: .area) }
            }
        }
    }

    private var quickAccess: some View {
        FormGroup("Miniatura") {
            FormRow("Mostrar Quick Access") { DSToggle("Quick Access", isOn: $prefs.showQuickAccess) }
            FormRow("Posição") {
                Picker("Posição", selection: $prefs.quickAccessCorner) { ForEach(Preferences.Corner.allCases, id: \.self) { Text($0.rawValue) } }.labelsHidden().fixedSize()
            }
            FormRow("Fechar sozinho", detail: "Pausa enquanto o mouse está em cima", last: true) {
                Picker("Fechar", selection: $prefs.quickAccessAutoClose) {
                    Text("Nunca").tag(0); Text("3 s").tag(3); Text("6 s").tag(6); Text("10 s").tag(10)
                }.labelsHidden().fixedSize()
            }
        }
    }

    private var recording: some View {
        VStack(alignment: .leading, spacing: 18) {
            FormGroup("Vídeo") {
                FormRow("Quadros por segundo") {
                    Picker("FPS", selection: $prefs.recordingFPS) { Text("30").tag(30); Text("60").tag(60) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                FormRow("Mostrar o cursor") { DSToggle("Cursor", isOn: $prefs.recordShowsCursor) }
                FormRow("Contagem 3-2-1 antes de gravar", last: true) { DSToggle("Contagem", isOn: $prefs.recordCountdown) }
            }
            FormGroup("Câmera e efeitos") {
                FormRow("Câmera", detail: "Arraste para um canto; clique alterna o modo apresentação") { DSToggle("Câmera", isOn: $prefs.recordCamera) }
                FormRow("Formato da câmera") {
                    Picker("Formato", selection: $prefs.recordCameraShape) {
                        ForEach(CameraShape.allCases) { Text($0.title).tag($0.rawValue) }
                    }.labelsHidden().fixedSize().disabled(!prefs.recordCamera)
                }
                FormRow("Destacar cliques", detail: "Anel âmbar; botão direito em azul") { DSToggle("Cliques", isOn: $prefs.recordHighlightClicks) }
                FormRow("Mostrar teclas", detail: InputMonitor.canReadKeys ? "Atalhos como ⌘⇧K aparecem embaixo da área" : "Precisa de Acessibilidade (Ajustes do Sistema › Privacidade e Segurança)") {
                    DSToggle("Teclas", isOn: $prefs.recordKeystrokes)
                }
                FormRow("Todas as teclas", detail: "Desligado: só combinações com ⌘, ⌃ ou ⌥", last: true) {
                    DSToggle("Todas", isOn: $prefs.recordAllKeys).disabled(!prefs.recordKeystrokes)
                }
            }
            Text("Câmera, cliques e teclas entram no vídeo ao gravar uma área ou a tela; na gravação de uma janela só a janela aparece.")
                .font(DS.Font.callout).foregroundStyle(DS.Label.tertiary).padding(.top, -10)
            FormGroup("Áudio") {
                FormRow("Microfone", detail: "Para narrar a gravação") { DSToggle("Mic", isOn: $prefs.recordMicrophone) }
                FormRow("Áudio do sistema", detail: "O som dos apps que estão tocando", last: true) { DSToggle("Sistema", isOn: $prefs.recordSystemAudio) }
            }
            FormGroup {
                FormRow("Ativar Não Perturbe durante a gravação",
                        detail: "O macOS não deixa apps ligarem o Foco. Crie no app Atalhos “\(FocusMode.onName)” e “\(FocusMode.offName)” (ação Definir Foco) e o Shotport usa os dois.",
                        last: true) { DSToggle("Não Perturbe", isOn: $prefs.doNotDisturbWhileRecording) }
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 18) {
            let conflicts = SystemShortcuts.currentConflicts()
            if !conflicts.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Status.warning)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(ListFormatter.localizedString(byJoining: conflicts)) também \(conflicts.count == 1 ? "está ligado" : "estão ligados") no macOS").font(DS.Font.headline)
                        Text("Os dois apps respondem à mesma tecla. Desligue os do sistema em Teclado › Atalhos de Teclado › Capturas de Tela, ou troque o atalho aqui embaixo.")
                            .font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Abrir Ajustes do Sistema") { AppController.openKeyboardShortcutsSettings() }.buttonStyle(DSButtonStyle(.secondary))
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.accentSoft, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
            }
            FormGroup("Captura") { rows([.area, .window, .fullscreen, .scrolling, .timer, .text, .translate]) }
            FormGroup("Gravação") { rows([.recordScreen, .recordGIF]) }
            FormGroup("Outros") { rows([.allInOne, .history]) }
        }
    }

    private func rows(_ actions: [CaptureAction]) -> some View {
        ForEach(actions.indices, id: \.self) { i in
            FormRow(actions[i].title, last: i == actions.count - 1) { KeyboardShortcuts.Recorder(for: actions[i].shortcutName) }
        }
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 18) {
            FormGroup("Automação") {
                FormRow("Comandos por link", detail: "shotport://capture/area, /record/screen… (Raycast, Alfred, scripts)") {
                    DSToggle("Links", isOn: $prefs.urlCommands)
                }
                FormRow("Devolver o arquivo a quem pediu", detail: "x-success recebe o caminho da captura (só esquemas de app, não sites)") {
                    DSToggle("Retorno", isOn: $prefs.urlCallbacks).disabled(!prefs.urlCommands)
                }
                FormRow("Links disponíveis", detail: "Captura, gravação, Histórico e Ajustes") {
                    Button("Copiar lista") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ShotportLink.catalogText, forType: .string)
                        Toast.show("Links copiados", symbol: "link")
                    }.buttonStyle(DSButtonStyle(.secondary))
                }
                FormRow("App Atalhos e Spotlight", detail: "Capturar área, tela cheia, janela, texto; gravar e parar", last: true) {
                    Button("Abrir Atalhos") {
                        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") { NSWorkspace.shared.open(u) }
                    }.buttonStyle(DSButtonStyle(.secondary))
                }
            }
            FormGroup("Família Port") {
                FormRow("Clipport", detail: "Capturas copiadas entram no histórico do Clipport sozinhas") { installed("app.clipport.mac") }
                FormRow("Meetport", detail: "Pede capturas de slide por link e recebe o arquivo de volta", last: true) { installed("app.meetport.mac") }
            }
            FormGroup("Histórico") {
                FormRow("Guardar capturas por", last: true) {
                    Picker("Guardar", selection: $prefs.historyRetentionDays) {
                        Text("7 dias").tag(7); Text("30 dias").tag(30); Text("90 dias").tag(90); Text("Sempre").tag(0)
                    }.labelsHidden().fixedSize()
                }
            }
            FormGroup("Manutenção") {
                FormRow("Boas-vindas", detail: "Permissões e atalhos do primeiro uso") {
                    Button("Reabrir") { app?.showOnboarding() }.buttonStyle(DSButtonStyle(.secondary))
                }
                FormRow("Redefinir permissões", detail: "Apaga as permissões do Shotport no macOS; o app pede de novo", last: true) {
                    Button("Redefinir…") { app?.resetPermissions() }.buttonStyle(DSButtonStyle(.secondary))
                }
            }
        }
    }

    private func installed(_ bundleID: String) -> some View {
        let ok = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        return Text(ok ? "Instalado" : "Não instalado").font(DS.Font.callout)
            .foregroundStyle(ok ? DS.Label.primary : DS.Label.secondary)
            .padding(.horizontal, 8).frame(height: 22)
            .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
    }

    private func comingSoon(_ text: String) -> some View {
        Text(text).font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Pasta e nome

    private var folderMenu: some View {
        Menu(prefs.saveFolderName) {
            ForEach([FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .picturesDirectory, .downloadsDirectory], id: \.rawValue) { dir in
                let url = FileManager.default.urls(for: dir, in: .userDomainMask)[0]
                Button(FileManager.default.displayName(atPath: url.path)) { prefs.saveFolder = url }
            }
            Divider()
            Button("Escolher…") { chooseFolder() }
        }
        .fixedSize()
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.directoryURL = prefs.saveFolder
        if p.runModal() == .OK, let url = p.url { prefs.saveFolder = url }
    }

    private var fileNameProblem: FileNameTemplate.Problem? { FileNameTemplate(prefs.fileNameTemplate).problem }

    private var fileNameDetail: String {
        switch fileNameProblem {
        case .empty: return "Nome vazio: usando o padrão"
        case .unknownToken(let t): return "\(t) não existe. Use {date} {time} {app} {mode}"
        case .invalidCharacter(let c): return "\"\(c)\" não pode ir no nome do arquivo"
        case nil:
            let ext = prefs.imageFormat == .png ? "png" : prefs.imageFormat == .jpeg ? "jpg" : "heic"
            return FileNameTemplate(prefs.fileNameTemplate).render(date: Date(), app: "Safari", mode: "Área") + ".\(ext)"
        }
    }
}
