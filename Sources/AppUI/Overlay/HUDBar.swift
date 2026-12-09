import DesignSystem
import SwiftUI

/// HUD All-in-One (tela 02 item 5): modos, proporção, opções e Capturar.
struct HUDBar: View {
    @Bindable var c: OverlayController

    var body: some View {
        @Bindable var prefs = c.prefs
        HStack(spacing: 2) {
            ForEach(OverlayMode.allCases, id: \.self) { m in
                Button { c.setMode(m) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: m.symbol).font(.system(size: 15, weight: .regular)).frame(height: 18)
                        Text(m.title).font(.system(size: 10, weight: .medium))
                    }
                    .frame(width: 54, height: 44)
                    .foregroundStyle(c.mode == m ? AnyShapeStyle(DS.Label.onAccent) : AnyShapeStyle(DS.Label.primary))
                    .background(c.mode == m ? AnyShapeStyle(DS.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: DS.Radius.r8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(m.isAvailable ? 1 : 0.35)
                .help(m.isAvailable ? "\(m.title) (\(m.rawValue))" : "\(m.title) chega na Onda \(m.wave)")
            }
            Rectangle().fill(DS.separator).frame(width: 1, height: 32).padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 3) {
                Menu {
                    ForEach(AspectRatio.allCases, id: \.self) { r in
                        Button { c.setRatio(r) } label: { if c.ratio == r { Label(r.label, systemImage: "checkmark") } else { Text(r.label) } }
                    }
                } label: {
                    HStack(spacing: 3) { Text(c.ratio.label); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(DS.Label.primary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .disabled(!c.mode.usesSelection)
                Menu {
                    Toggle("Mostrar cursor na captura", isOn: $prefs.captureShowsCursor)
                    Toggle("Sombra da janela", isOn: $prefs.windowShadow)
                } label: {
                    HStack(spacing: 3) { Image(systemName: "gearshape"); Text("Cursor · Sombra") }
                        .font(.system(size: 10)).foregroundStyle(DS.Label.secondary)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            .padding(.trailing, 8)
            Button { c.commit() } label: {
                HStack(spacing: 5) { Text(c.mode == .timer ? "Iniciar 5 s" : "Capturar"); Image(systemName: "return").font(.system(size: 11, weight: .semibold)) }
            }
            .buttonStyle(DSButtonStyle(.primary))
        }
        .padding(6)
        .background(DS.Background.hud, in: RoundedRectangle(cornerRadius: DS.Radius.r12))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r12).strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        .padding(OverlayController.hudShadowPad)
        .focusable(false)
    }
}
