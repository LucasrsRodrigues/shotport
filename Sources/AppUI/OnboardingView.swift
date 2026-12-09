import AppKit
import DesignSystem
import KeyboardShortcuts
import SwiftUI

/// Primeiro uso (tela 12): passo 1 permissões, passo 2 atalhos.
struct OnboardingView: View {
    @Bindable var permissions: Permissions
    var startStep = 1
    var onFinish: () -> Void = {}
    @State private var step = 1
    @State private var replaceSystem = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            if step == 1 { permissionsStep.transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading))) }
            else { shortcutsStep.transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing))) }
        }
        .frame(width: 560)
        .background(DS.Background.window)
        .scaleEffect(appeared ? 1 : 0.96).opacity(appeared ? 1 : 0)
        .onAppear { step = startStep; withAnimation(DS.Motion.base) { appeared = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in permissions.refresh() }
    }

    // MARK: Passo 1

    private var permissionsStep: some View {
        VStack(spacing: 20) {
            AppIconView().frame(width: 96, height: 96).padding(.top, 8)
            Text("Bem-vindo ao Shotport").font(DS.Font.largeTitle).foregroundStyle(DS.Label.primary)
            Text("Duas permissões e você já pode capturar. O resto é opcional e pode ficar para depois.")
                .font(DS.Font.body).foregroundStyle(DS.Label.secondary).multilineTextAlignment(.center).frame(width: 440)
            VStack(spacing: 8) {
                PermissionRow(kind: .screen, title: "Gravação de Tela", detail: "Obrigatória para capturar e gravar", symbol: "display", permissions: permissions, required: true)
                PermissionRow(kind: .microphone, title: "Microfone", detail: "Para narrar gravações (opcional)", symbol: "mic", permissions: permissions)
                PermissionRow(kind: .camera, title: "Câmera", detail: "Para a bolha da webcam (opcional)", symbol: "web.camera", permissions: permissions)
                PermissionRow(kind: .accessibility, title: "Acessibilidade", detail: "Para mostrar teclas e rolar sozinho (opcional)", symbol: "keyboard", permissions: permissions)
            }
            StepDots(current: 1)
            HStack(spacing: 10) {
                Spacer()
                Button("Agora não") { onFinish() }.buttonStyle(DSButtonStyle(.plain))
                Button("Continuar") { withAnimation(DS.Motion.slow) { step = 2 } }
                    .buttonStyle(DSButtonStyle(.primary)).keyboardShortcut(.defaultAction)
                    .disabled(permissions[.screen] != .granted)
            }
        }
        .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 28)
    }

    // MARK: Passo 2

    private var shortcutsStep: some View {
        VStack(spacing: 20) {
            Text("Seus atalhos").font(DS.Font.title2).foregroundStyle(DS.Label.primary).padding(.top, 8)
            Text("Os atalhos do Shotport podem substituir os do macOS. Você muda tudo depois em Ajustes › Atalhos.")
                .font(DS.Font.body).foregroundStyle(DS.Label.secondary).multilineTextAlignment(.center).frame(width: 420)
            VStack(spacing: 0) {
                let list: [CaptureAction] = [.area, .fullscreen, .allInOne, .recordScreen, .text]
                ForEach(list.indices, id: \.self) { i in
                    HStack {
                        Text(list[i].title).font(DS.Font.body).foregroundStyle(DS.Label.primary)
                        Spacer()
                        Kbd(KeyboardShortcuts.getShortcut(for: list[i].shortcutName)?.description ?? "—")
                    }
                    .padding(.vertical, 9).padding(.horizontal, 14)
                    .overlay(alignment: .bottom) { if i < list.count - 1 { Rectangle().fill(DS.separator).frame(height: 1) } }
                }
            }
            .background(DS.Background.sidebar, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10).strokeBorder(DS.separator))
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Usar no lugar dos atalhos do macOS").font(DS.Font.headline).foregroundStyle(DS.Label.primary)
                    Text("Desliga ⌘⇧3/4/5 do sistema (abre Ajustes do Sistema › Teclado)").font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
                }
                Spacer()
                DSToggle("Substituir", isOn: Binding(get: { replaceSystem }, set: { v in
                    replaceSystem = v
                    if v { AppController.openKeyboardShortcutsSettings() }
                }))
            }
            HStack {
                Button("Voltar") { withAnimation(DS.Motion.slow) { step = 1 } }.buttonStyle(DSButtonStyle(.secondary))
                Spacer()
                Button("Concluir") { onFinish() }.buttonStyle(DSButtonStyle(.primary)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 28)
    }
}

struct PermissionRow: View {
    let kind: Permissions.Kind
    let title: String
    let detail: String
    let symbol: String
    @Bindable var permissions: Permissions
    var required = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(DS.accent)
                .frame(width: 32, height: 32).background(DS.accentSoft, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.Font.headline).foregroundStyle(DS.Label.primary)
                Text(detail).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            }
            Spacer()
            trailing.animation(DS.Motion.base, value: permissions[kind])
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10).strokeBorder(DS.separator))
    }

    @ViewBuilder private var trailing: some View {
        switch permissions[kind] {
        case .granted:
            Label("Concedida", systemImage: "checkmark").font(DS.Font.callout.weight(.medium)).foregroundStyle(DS.Status.success)
                .transition(.opacity)
        case .denied where kind == .screen && permissions.screenNeedsRelaunch:
            HStack(spacing: 6) {
                Button("Abrir Ajustes") { permissions.openSettings(kind) }.buttonStyle(DSButtonStyle(.plain))
                Button("Reabrir") { permissions.relaunch() }.buttonStyle(DSButtonStyle(.primary))
            }
        case .denied:
            Button("Negada · Abrir Ajustes") { permissions.openSettings(kind) }.buttonStyle(DSButtonStyle(.plain))
        case .notDetermined:
            Button("Permitir…") { permissions.request(kind) }.buttonStyle(DSButtonStyle(required ? .primary : .secondary))
        }
    }
}

struct StepDots: View {
    let current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...2, id: \.self) { i in
                Capsule().fill(i == current ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.Fill.pressed)).frame(width: i == current ? 18 : 6, height: 6)
            }
        }
    }
}

/// Ícone do app (Figma 7:459), desenhado: squircle com gradiente âmbar, aro e visor.
struct AppIconView: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0xFDE047), Color(hex: 0xB45309)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(LinearGradient(colors: [Color(hex: 0xFEFCE8), Color(hex: 0xFDE68A), Color(hex: 0x92400E)], startPoint: .top, endPoint: .bottom))
                    .frame(width: s * 0.72)
                Circle().fill(LinearGradient(colors: [Color(hex: 0x422006), Color(hex: 0x140B01)], startPoint: .top, endPoint: .bottom))
                    .frame(width: s * 0.6)
                Image(nsImage: MenuBarIcon.image()).resizable().renderingMode(.template).foregroundStyle(.white)
                    .frame(width: s * 0.36, height: s * 0.36)
                Circle().fill(Color(hex: 0xEF4444)).frame(width: s * 0.075)
            }
            .shadow(color: .black.opacity(0.18), radius: s * 0.04, y: s * 0.02)
        }
    }
}
