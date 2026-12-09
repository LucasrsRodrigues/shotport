import AppKit
import AppUI

// swift run Snapshots [pasta]: PNGs das telas (claro/escuro) para comparar com o Figma.
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "docs/images/screens")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

MainActor.assumeIsolated {
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for scene in SnapshotSupport.Scene.allCases {
        for dark in [false, true] {
            let w = SnapshotSupport.window(scene, dark: dark)
            spin(0.8)
            let file = out.appendingPathComponent("\(scene.rawValue)-\(dark ? "escuro" : "claro").png")
            try? SnapshotSupport.png(w)?.write(to: file)
            print("✓ \(file.lastPathComponent)")
            w.orderOut(nil)
        }
    }
}
