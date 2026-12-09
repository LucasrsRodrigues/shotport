import Capture
import CoreGraphics
import Foundation
import Studio
import AVFoundation
import ImageIO

// Provas offline da Fase 0. Uso: shot <comando> [opções]
//   scroll-sim [runs]           junção de rolagem: rows × vision × auto em páginas sintéticas
//   demo <saida.mov> [s]        gera "gravação de tela" sintética 1080p60 + <saida>.json com cursor/cliques
//   gif <entrada.mov> <saida.gif> [maximum|social|web]
//   zoom <entrada.mov> <eventos.json> <saida.mp4>

func seconds(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
func mb(_ b: Int) -> String { String(format: "%.2f MB", Double(b) / 1_048_576) }

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "scroll-sim":
    let runs = Int(args.dropFirst().first ?? "") ?? 12
    // Larguras de 1× e 2× (Retina), passos pequenos e grandes, com e sem barras fixas.
    let cases: [(w: Int, h: Int, header: Int, footer: Int)] = [(1200, 700, 0, 0), (1200, 700, 88, 0), (2400, 1500, 176, 96), (1600, 900, 120, 60)]
    for method in ScrollOffset.Method.allCases {
        var ok = 0, total = 0, frames = 0, fails = 0, fallbacks = 0
        var time = Duration.zero
        for run in 0..<runs {
            let c = cases[run % cases.count]
            let page = syntheticPage(width: c.w, height: c.h * 8, seed: UInt64(run + 1))
            var r = RNG(s: UInt64(run * 31 + 5))
            var tops = [0]
            let usable = c.h - c.header - c.footer
            while tops.last! < page.height - c.h {
                // passos de 2% a 85% da área útil (rolagem lenta até rápida de trackpad)
                tops.append(min(page.height - c.h, tops.last! + max(3, Int(Double(usable) * (0.02 + r.next() * 0.83)))))
            }
            let session = ScrollSession(method: method)
            let clock = ContinuousClock.now
            for t in tops { session.add(scrollFrame(page: page, top: t, height: c.h, header: c.header, footer: c.footer)) }
            time += ContinuousClock.now - clock
            frames += tops.count; fails += session.stats.failed; fallbacks += session.stats.visionFallbacks
            let expected = scrollFrame(page: page, top: 0, height: page.height, header: c.header, footer: c.footer)
            total += 1
            if let img = session.image, differingRows(img, expected) == 0 { ok += 1 }
            else if let img = session.image { print("  \(method) run \(run) \(c.w)x\(c.h): altura \(img.height)/\(expected.height), linhas diferentes \(differingRows(img, expected))") }
        }
        print(String(format: "%@: %d/%d páginas idênticas · %d quadros · falhas %d · fallback Vision %d · %.1f ms/quadro",
                     method.rawValue, ok, total, frames, fails, fallbacks, seconds(time) * 1000 / Double(frames)))
    }

case "offset-check":
    // Erro do Vision por tamanho do passo (fração da área útil).
    let page = syntheticPage(width: 1200, height: 8000, seed: 3)
    let fixed = FixedRegions(header: 88, footer: 0)
    for frac in [0.01, 0.05, 0.1, 0.2, 0.3, 0.5, 0.7, 0.85] {
        var errs: [Int] = [], rowsOK = 0, n = 0
        for k in 0..<20 {
            let top = 200 + k * 300, d = Int(612 * frac)
            let a = scrollFrame(page: page, top: top, height: 700, header: 88, footer: 0)
            let b = scrollFrame(page: page, top: top + d, height: 700, header: 88, footer: 0)
            if let v = ScrollOffset.vision(from: a, to: b, ignoring: fixed) { errs.append(v - d) }
            if ScrollOffset.rowMatch(from: a, to: b, ignoring: fixed) == d { rowsOK += 1 }
            n += 1
        }
        let exact = errs.filter { $0 == 0 }.count
        print(String(format: "passo %2.0f%%: vision exato %d/%d, erro médio %.1f px, pior %d · rows exato %d/%d", frac * 100, exact, n,
                     Double(errs.map { abs($0) }.reduce(0, +)) / Double(max(1, errs.count)), errs.map { abs($0) }.max() ?? -1, rowsOK, n))
    }

case "sheet":
    // Folha de contato: quadros do vídeo em instantes dados → PNG (para conferir o zoom a olho).
    do {
        let a = Array(args)
        let asset = AVURLAsset(url: URL(fileURLWithPath: a[1]))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 480, height: 270)
        let times = a.dropFirst(3).compactMap(Double.init)
        let cols = 4, rows = (times.count + cols - 1) / cols
        let ctx = CGContext(data: nil, width: cols * 480, height: rows * 270, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: bgra)!
        for (i, t) in times.enumerated() {
            let (img, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            ctx.draw(img, in: CGRect(x: (i % cols) * 480, y: (rows - 1 - i / cols) * 270, width: 480, height: 270))
        }
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        print("folha: \(times.count) quadros → \(a[2])")
    }

case "sync":
    let a = Array(args)
    print("sincronia: " + (try await Sync.report(url: URL(fileURLWithPath: a[1]), x: Int(a[2])!, y: Int(a[3])!)))

case "peaks":
    // Pico por 100 ms de cada faixa de áudio (diagnóstico da sincronia).
    let asset = AVURLAsset(url: URL(fileURLWithPath: Array(args)[1]))
    for (k, track) in try await asset.loadTracks(withMediaType: .audio).enumerated() {
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                                                     AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1])
        r.add(o); r.startReading()
        var bins = [Float](repeating: 0, count: 400), t0: Double?
        while let sb = o.copyNextSampleBuffer() {
            guard let b = sb.dataBuffer else { continue }
            let n = CMBlockBufferGetDataLength(b) / 4
            var d = [Float](repeating: 0, count: n); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: n * 4, destination: &d)
            if t0 == nil { t0 = sb.presentationTimeStamp.seconds }
            let ts = sb.presentationTimeStamp.seconds - t0!
            for (i, v) in d.enumerated() { let bi = Int((ts + Double(i) / 48_000) * 10); if bi < bins.count { bins[bi] = max(bins[bi], abs(v)) } }
        }
        print("faixa \(k): " + bins.prefix(160).map { String(format: "%.2f", $0) }.joined(separator: " "))
    }

case "demo":
    let out = URL(fileURLWithPath: Array(args)[1])
    let secs = Double(args.dropFirst(2).first ?? "") ?? 30
    let clock = ContinuousClock.now
    let ev = try await makeDemo(to: out, seconds: secs)
    try JSONEncoder().encode(ev).write(to: out.deletingPathExtension().appendingPathExtension("json"))
    let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    print(String(format: "demo %.0fs 1920x1080@60 → %@ (%@), %d cliques, gerado em %.1fs", secs, out.lastPathComponent, mb(size), ev.clicks.count, seconds(ContinuousClock.now - clock)))

case "gif":
    let a = Array(args)
    let q = GIFQuality(rawValue: a.count > 3 ? a[3] : "social") ?? .social
    let clock = ContinuousClock.now
    let r = try await GIFExporter.export(source: URL(fileURLWithPath: a[1]), to: URL(fileURLWithPath: a[2]), quality: q)
    print(String(format: "gif %@: %d quadros · %@ · %.1fs para exportar", q.rawValue, r.frames, mb(r.bytes), seconds(ContinuousClock.now - clock)))

case "zoom":
    let a = Array(args)
    let ev = try JSONDecoder().decode(DemoEvents.self, from: Data(contentsOf: URL(fileURLWithPath: a[2])))
    let segs = AutoZoom.segments(clicks: ev.clicks, duration: ev.duration)
    let path = CameraPath(segments: segs, cursor: ev.cursor, duration: ev.duration, fps: ev.fps)
    let c = path.comfort(segments: segs)
    for g in segs { print(String(format: "  trecho %.2f–%.2fs %.1f×", g.start, g.end, g.scale)) }
    print(String(format: "zoom: %d cliques → %d trechos · panorâmica máx %.2f recortes/s · escala máx %.2f×/s · balanço %.4f",
                 ev.clicks.count, segs.count, c.maxPanSpeed, c.maxZoomRate, c.maxOvershoot))
    let r = try await ZoomRenderer.render(source: URL(fileURLWithPath: a[1]), to: URL(fileURLWithPath: a[3]), path: path)
    print(String(format: "render: %d quadros de %.1fs em %.1fs → %.1f× tempo real", r.frames, r.videoDuration, r.seconds, r.videoDuration / r.seconds))

default:
    print("uso: shot scroll-sim [runs] | demo <out.mov> [s] | gif <in.mov> <out.gif> [q] | zoom <in.mov> <ev.json> <out.mp4>")
}
