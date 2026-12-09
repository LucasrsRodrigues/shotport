import AppKit
import DesignSystem
import SwiftUI

/// Contagem do Timer: número grande no centro da área, sem som, e a captura no fim.
/// O painel sai da tela antes da captura (e o app inteiro já fica fora do filtro).
@MainActor
enum Countdown {
    final class Model: ObservableObject { @Published var n: Int; init(_ n: Int) { self.n = n } }

    /// Devolve uma função que cancela a contagem (chama `cancelled`).
    @discardableResult
    static func run(seconds: Int, around rect: CGRect, caption: String? = nil, then action: @escaping @MainActor () -> Void,
                    cancelled: @escaping @MainActor () -> Void = {}) -> () -> Void {
        let model = Model(seconds)
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let size = CGSize(width: caption == nil ? 132 : 220, height: caption == nil ? 132 : 170)
        let frame = CGRect(x: rect.midX - size.width / 2, y: mainH - rect.midY - size.height / 2, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CountdownView(model: model, caption: caption))
        panel.orderFrontRegardless()
        var stopped = false

        func tick() {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard !stopped else { return }
                if model.n > 1 { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { model.n -= 1 }; tick() }
                else {
                    stopped = true
                    panel.orderOut(nil)
                    try? await Task.sleep(for: .milliseconds(60))
                    action()
                }
            }
        }
        tick()
        return {
            guard !stopped else { return }
            stopped = true
            panel.orderOut(nil)
            cancelled()
        }
    }

    struct CountdownView: View {
        @ObservedObject var model: Model
        var caption: String?
        var body: some View {
            if let caption {
                VStack(spacing: 10) {
                    Text("\(model.n)")
                        .font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(countsDown: true))
                        .frame(width: 96, height: 96)
                        .background(Color(hex: 0x1D1D1F), in: Circle())
                    Text(caption).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
                }
                .padding(18)
                .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r14))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.r14).strokeBorder(DS.separator))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { plain }
        }

        private var plain: some View {
            Text("\(model.n)")
                .font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(countsDown: true))
                .frame(width: 112, height: 112)
                .background(.black.opacity(0.6), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
                .frame(width: 132, height: 132)
        }
    }
}

/// Toast da tela 04 item 5: 1,6 s no centro inferior da tela ativa, entra 200 ms de baixo.
@MainActor
enum Toast {
    enum Style { case success, info, warning }
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    /// Toast de 1,6 s. Com `action` fica até a pessoa clicar ou fechar (tela 13: "não some sozinho").
    static func show(_ text: String, symbol: String = "checkmark.circle.fill", style: Style = .success,
                     action: (title: String, run: () -> Void)? = nil, hideAfter: Double? = nil) {
        hideTask?.cancel()
        panel?.orderOut(nil)
        let host = NSHostingView(rootView: ToastView(text: text, symbol: symbol, style: style, actionTitle: action?.title,
                                                     onAction: { dismiss(); action?.run() }, onClose: { dismiss() }))
        let size = host.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let target = CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 40, width: size.width, height: size.height)
        let p = NSPanel(contentRect: target.offsetBy(dx: 0, dy: -12), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = action == nil
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        p.alphaValue = 0
        p.orderFrontRegardless()
        panel = p
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().setFrame(target, display: true)
            p.animator().alphaValue = 1
        }
        guard action == nil || hideAfter != nil else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(hideAfter ?? 1.6))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }

    static func dismiss() {
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.2; p.animator().alphaValue = 0 },
                                             completionHandler: { Task { @MainActor in p.orderOut(nil) } })
    }
}

struct ToastView: View {
    let text: String
    let symbol: String
    var style: Toast.Style = .success
    var actionTitle: String?
    var onAction: () -> Void = {}
    var onClose: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(DS.Font.headline).foregroundStyle(DS.Label.primary)
            if let actionTitle {
                Button(actionTitle, action: onAction).buttonStyle(DSButtonStyle(.secondary)).controlSize(.small)
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.Label.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, actionTitle == nil ? 9 : 6)
        .background(DS.Background.elevated, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .padding(16)
    }

    private var tint: AnyShapeStyle {
        switch style {
        case .success: AnyShapeStyle(DS.Status.success)
        case .info: AnyShapeStyle(DS.Label.secondary)
        case .warning: AnyShapeStyle(DS.Status.warning)
        }
    }
}
