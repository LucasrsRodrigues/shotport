import AppKit
import Foundation
import Observation

/// Ajustes do Shotport (tela 11). Aplicam na hora, sem Salvar/Cancelar; guardados no UserDefaults.
@MainActor
@Observable
public final class Preferences {
    public enum ImageFormat: String, CaseIterable, Sendable { case png = "PNG", jpeg = "JPEG", heic = "HEIC" }
    public enum Corner: String, CaseIterable, Sendable { case bottomLeft = "Inferior esquerdo", bottomRight = "Inferior direito" }

    @ObservationIgnored private let d: UserDefaults

    // Geral
    public var launchAtLogin: Bool { didSet { d.set(launchAtLogin, forKey: "launchAtLogin") } }
    public var showDockIcon: Bool { didSet { d.set(showDockIcon, forKey: "showDockIcon") } }
    public var onboardingDone: Bool { didSet { d.set(onboardingDone, forKey: "onboardingDone") } }
    // Captura
    public var showQuickAccess: Bool { didSet { d.set(showQuickAccess, forKey: "showQuickAccess") } }
    public var copyToClipboard: Bool { didSet { d.set(copyToClipboard, forKey: "copyToClipboard") } }
    public var shutterSound: Bool { didSet { d.set(shutterSound, forKey: "shutterSound") } }
    public var freezeScreen: Bool { didSet { d.set(freezeScreen, forKey: "freezeScreen") } }
    public var saveFolder: URL { didSet { d.set(saveFolder.path, forKey: "saveFolder") } }
    public var imageFormat: ImageFormat { didSet { d.set(imageFormat.rawValue, forKey: "imageFormat") } }
    public var fileNameTemplate: String { didSet { d.set(fileNameTemplate, forKey: "fileNameTemplate") } }
    /// Opções do HUD (tela 02): cursor na captura e sombra na captura de janela.
    public var captureShowsCursor: Bool { didSet { d.set(captureShowsCursor, forKey: "captureShowsCursor") } }
    public var windowShadow: Bool { didSet { d.set(windowShadow, forKey: "windowShadow") } }
    // Quick Access
    public var quickAccessCorner: Corner { didSet { d.set(quickAccessCorner.rawValue, forKey: "quickAccessCorner") } }
    /// 0 = não fecha sozinho.
    public var quickAccessAutoClose: Int { didSet { d.set(quickAccessAutoClose, forKey: "quickAccessAutoClose") } }
    // Gravação
    public var recordingFPS: Int { didSet { d.set(recordingFPS, forKey: "recordingFPS") } }
    public var recordMicrophone: Bool { didSet { d.set(recordMicrophone, forKey: "recordMicrophone") } }
    public var recordSystemAudio: Bool { didSet { d.set(recordSystemAudio, forKey: "recordSystemAudio") } }
    public var recordShowsCursor: Bool { didSet { d.set(recordShowsCursor, forKey: "recordShowsCursor") } }
    public var recordHighlightClicks: Bool { didSet { d.set(recordHighlightClicks, forKey: "recordHighlightClicks") } }
    /// Onda 7: webcam, teclas na tela (só com modificador ou todas).
    public var recordCamera: Bool { didSet { d.set(recordCamera, forKey: "recordCamera") } }
    public var recordCameraShape: String { didSet { d.set(recordCameraShape, forKey: "recordCameraShape") } }
    public var recordKeystrokes: Bool { didSet { d.set(recordKeystrokes, forKey: "recordKeystrokes") } }
    public var recordAllKeys: Bool { didSet { d.set(recordAllKeys, forKey: "recordAllKeys") } }
    /// Onda 9: idioma de destino da tradução de área ("" = idioma do sistema).
    public var translateTarget: String { didSet { d.set(translateTarget, forKey: "translateTarget") } }
    /// Onda 10: links shotport:// e devolver o arquivo pelo x-success.
    public var urlCommands: Bool { didSet { d.set(urlCommands, forKey: "urlCommands") } }
    public var urlCallbacks: Bool { didSet { d.set(urlCallbacks, forKey: "urlCallbacks") } }
    public var recordCountdown: Bool { didSet { d.set(recordCountdown, forKey: "recordCountdown") } }
    public var doNotDisturbWhileRecording: Bool { didSet { d.set(doNotDisturbWhileRecording, forKey: "doNotDisturbWhileRecording") } }
    public var hideDesktopIconsWhileCapturing: Bool { didSet { d.set(hideDesktopIconsWhileCapturing, forKey: "hideDesktopIconsWhileCapturing") } }
    // Avançado
    public var historyRetentionDays: Int { didSet { d.set(historyRetentionDays, forKey: "historyRetentionDays") } }

    public init(defaults: UserDefaults = .standard) {
        let d = defaults
        self.d = defaults
        func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        func int(_ k: String, _ def: Int) -> Int { d.object(forKey: k) as? Int ?? def }
        launchAtLogin = bool("launchAtLogin", false)
        showDockIcon = bool("showDockIcon", false)
        onboardingDone = bool("onboardingDone", false)
        showQuickAccess = bool("showQuickAccess", true)
        copyToClipboard = bool("copyToClipboard", true)
        shutterSound = bool("shutterSound", false)
        freezeScreen = bool("freezeScreen", false)
        saveFolder = d.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        imageFormat = d.string(forKey: "imageFormat").flatMap(ImageFormat.init) ?? .png
        fileNameTemplate = d.string(forKey: "fileNameTemplate") ?? FileNameTemplate.default
        captureShowsCursor = bool("captureShowsCursor", false)
        windowShadow = bool("windowShadow", true)
        quickAccessCorner = d.string(forKey: "quickAccessCorner").flatMap(Corner.init) ?? .bottomLeft
        quickAccessAutoClose = int("quickAccessAutoClose", 6)
        recordingFPS = int("recordingFPS", 60)
        recordMicrophone = bool("recordMicrophone", false)
        recordSystemAudio = bool("recordSystemAudio", true)
        recordShowsCursor = bool("recordShowsCursor", true)
        recordHighlightClicks = bool("recordHighlightClicks", false)
        doNotDisturbWhileRecording = bool("doNotDisturbWhileRecording", true)
        recordCountdown = bool("recordCountdown", true)
        recordCamera = bool("recordCamera", false)
        recordCameraShape = d.string(forKey: "recordCameraShape") ?? "circle"
        recordKeystrokes = bool("recordKeystrokes", false)
        recordAllKeys = bool("recordAllKeys", false)
        translateTarget = d.string(forKey: "translateTarget") ?? ""
        urlCommands = bool("urlCommands", true)
        urlCallbacks = bool("urlCallbacks", true)
        hideDesktopIconsWhileCapturing = bool("hideDesktopIconsWhileCapturing", false)
        historyRetentionDays = int("historyRetentionDays", 30)
    }

    /// Nome amigável da pasta ("Mesa", "Imagens", "Downloads" ou o nome dela).
    public var saveFolderName: String { FileManager.default.displayName(atPath: saveFolder.path) }
}

/// Nome do arquivo com tokens {date} {time} {app} {mode} (tela 11, item 3).
public struct FileNameTemplate: Sendable, Equatable {
    public static let `default` = "Shotport {date} às {time}"
    public static let tokens = ["{date}", "{time}", "{app}", "{mode}"]

    public let template: String
    public init(_ template: String) { self.template = template }

    public enum Problem: Equatable, Sendable { case empty, unknownToken(String), invalidCharacter(Character) }

    /// Primeiro problema encontrado; `nil` = válido.
    public var problem: Problem? {
        let t = template.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .empty }
        if let c = t.first(where: { $0 == "/" || $0 == ":" }) { return .invalidCharacter(c) }
        var rest = Substring(t)
        while let open = rest.firstIndex(of: "{") {
            guard let close = rest[open...].firstIndex(of: "}") else { return .unknownToken(String(rest[open...])) }
            let token = String(rest[open...close])
            if !Self.tokens.contains(token) { return .unknownToken(token) }
            rest = rest[rest.index(after: close)...]
        }
        return nil
    }

    /// Nome sem extensão. Data e hora no formato do macOS ("2026-12-08" e "14.32.10").
    public func render(date: Date, app: String?, mode: String, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let time = String(format: "%02d.%02d.%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let name = (problem == nil ? template : Self.default)
            .replacingOccurrences(of: "{date}", with: day)
            .replacingOccurrences(of: "{time}", with: time)
            .replacingOccurrences(of: "{app}", with: app ?? "Shotport")
            .replacingOccurrences(of: "{mode}", with: mode)
        return name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".").trimmingCharacters(in: .whitespaces)
    }

    /// Caminho livre na pasta: acrescenta " 2", " 3"… se já existir.
    public static func uniqueURL(in folder: URL, name: String, ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while exists(url) { url = folder.appendingPathComponent("\(name) \(n)").appendingPathExtension(ext); n += 1 }
        return url
    }
}
