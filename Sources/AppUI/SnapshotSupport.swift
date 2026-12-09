import AppKit
import Capture
import SwiftUI

/// Telas para `swift run Snapshots`: renderiza em PNG (claro/escuro) para comparar com o Figma.
@MainActor
public enum SnapshotSupport {
    public enum Scene: String, CaseIterable, Sendable {
        case settingsCapture = "11-ajustes-captura"
        case settingsShortcuts = "11b-ajustes-atalhos"
        case settingsGeneral = "11c-ajustes-geral"
        case settingsAdvanced = "11d-ajustes-avancado"
        case onboarding1 = "12-primeiro-uso-permissoes"
        case onboarding2 = "12b-primeiro-uso-atalhos"
        case menuIcon = "01-icone-barra-de-menu"
        case overlay = "02-selecao-hud"
        case quickAccess = "04-quick-access"
        case history = "10-historico"
        case editor = "05-editor"
        case beautify = "06-fundo"
        case pin = "07-pin"
        case scrolling = "03-rolagem"
        case states = "13-estados"
        case recording = "08-gravando"
        case studio = "09-studio"
        case translate = "14-traducao"
        case combine = "15-combinar"
        case measure = "16-medir"
    }

    public static func window(_ scene: Scene, dark: Bool) -> NSWindow {
        let prefs = Preferences(defaults: UserDefaults(suiteName: "app.shotport.snapshots.prefs")!)
        let perms = Permissions()
        perms.override = [.screen: .granted, .microphone: .notDetermined, .camera: .notDetermined, .accessibility: .notDetermined]
        perms.refresh()
        let view: AnyView
        let size: CGSize
        switch scene {
        case .settingsCapture: view = AnyView(SettingsView(prefs: prefs, app: nil, section: .capture)); size = CGSize(width: 780, height: 540)
        case .settingsShortcuts: view = AnyView(SettingsView(prefs: prefs, app: nil, section: .shortcuts)); size = CGSize(width: 780, height: 540)
        case .settingsGeneral: view = AnyView(SettingsView(prefs: prefs, app: nil, section: .general)); size = CGSize(width: 780, height: 540)
        case .settingsAdvanced: view = AnyView(SettingsView(prefs: prefs, app: nil, section: .advanced)); size = CGSize(width: 780, height: 540)
        case .onboarding1: view = AnyView(OnboardingView(permissions: perms, startStep: 1)); size = CGSize(width: 560, height: 600)
        case .onboarding2: view = AnyView(OnboardingView(permissions: perms, startStep: 2)); size = CGSize(width: 560, height: 520)
        case .overlay:
            let d = DisplayInfo(id: 9_999, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
            let c = OverlayController(capture: CaptureService(prefs: prefs), prefs: prefs)
            return host(c.snapshotView(display: d, background: FakeDesktop.image()), size: d.frame.size, dark: dark)
        case .quickAccess:
            let v = NSHostingView(rootView: QuickAccessScene())
            v.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
            return host(v, size: v.frame.size, dark: dark)
        case .history:
            view = AnyView(HistoryView(store: FakeDesktop.historyStore(), prefs: prefs, selection: []))
            size = CGSize(width: 1200, height: 780)
        case .editor, .beautify:
            let m = FakeDesktop.editorModel(background: scene == .beautify)
            view = AnyView(EditorView(model: m, actions: EditorActions()))
            size = CGSize(width: 1240, height: 780)
        case .pin:
            view = AnyView(PinScene()); size = CGSize(width: 1440, height: 900)
        case .scrolling:
            view = AnyView(ScrollScene()); size = CGSize(width: 1440, height: 900)
        case .recording:
            view = AnyView(RecordingScene()); size = CGSize(width: 1440, height: 900)
        case .studio:
            let (m, still) = FakeDesktop.studio()
            view = AnyView(StudioView(model: m, stillPreview: still)); size = CGSize(width: 1320, height: 830)
        case .states:
            view = AnyView(StatesScene()); size = CGSize(width: 760, height: 460)
        case .translate:
            view = AnyView(TranslateScene()); size = CGSize(width: 1440, height: 900)
        case .combine:
            view = AnyView(CombineView(model: FakeDesktop.combineModel(), onSave: {})); size = CGSize(width: 1240, height: 780)
        case .measure:
            let m = FakeDesktop.editorModel(background: false)
            m.markup.annotations = []; m.selectedID = nil
            m.tool = .measure; m.showRulers = true
            m.guidesY = [422]
            m.measure = CGRect(x: 906, y: 486, width: 496, height: 192)
            m.optionHeld = true
            m.cursor = CGPoint(x: 1530, y: 760)
            view = AnyView(EditorView(model: m, actions: EditorActions())); size = CGSize(width: 1240, height: 780)
        case .menuIcon:
            view = AnyView(HStack(spacing: 24) {
                Image(nsImage: DesignSystemIcon.menu).resizable().frame(width: 36, height: 36)
                AppIconView().frame(width: 128, height: 128)
            }.padding(24))
            size = CGSize(width: 260, height: 176)
        }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let fits = scene == .onboarding1 || scene == .onboarding2
        let host = NSHostingView(rootView: fits ? AnyView(view) : AnyView(view.frame(width: size.width, height: size.height, alignment: .top)))
        w.contentView = host
        if fits { w.setContentSize(host.fittingSize) }
        w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        w.orderFrontRegardless()
        return w
    }

    private static func host(_ v: NSView, size: CGSize, dark: Bool) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = v
        w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        w.orderFrontRegardless()
        return w
    }

    public static func png(_ w: NSWindow) -> Data? {
        guard let v = w.contentView?.superview ?? w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

import DesignSystem
enum DesignSystemIcon { @MainActor static var menu: NSImage { MenuBarIcon.image() } }
