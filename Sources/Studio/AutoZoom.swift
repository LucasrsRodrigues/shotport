import CoreGraphics
import Foundation

/// Posição do cursor (normalizada 0–1, origem em cima à esquerda) num instante da gravação.
public struct CursorSample: Codable, Sendable, Equatable {
    public var t: Double, x: Double, y: Double
    public init(t: Double, x: Double, y: Double) { self.t = t; self.x = x; self.y = y }
}

/// Clique registrado durante a gravação (mesmo espaço do cursor).
public typealias ClickEvent = CursorSample

/// Trecho com zoom (as rampas de entrada e saída ficam por conta das molas da câmera).
public struct ZoomSegment: Codable, Sendable, Equatable {
    public var start: Double, end: Double, scale: Double
    public init(start: Double, end: Double, scale: Double) { self.start = start; self.end = end; self.scale = scale }
}

/// Câmera num quadro: escala e centro do recorte (normalizado).
public struct CameraState: Sendable, Equatable {
    public var scale: Double, cx: Double, cy: Double
    public static let identity = CameraState(scale: 1, cx: 0.5, cy: 0.5)

    /// Recorte em pixels de um quadro `size`, origem em cima à esquerda.
    public func viewport(in size: CGSize) -> CGRect {
        let w = size.width / scale, h = size.height / scale
        return CGRect(x: cx * size.width - w / 2, y: cy * size.height - h / 2, width: w, height: h)
    }
}

public enum AutoZoom {
    public struct Options: Sendable {
        /// O zoom começa este tempo antes do clique (a câmera já chega no lugar).
        public var lead = 0.6
        /// E segura este tempo depois do último clique do grupo.
        public var hold = 2.0
        /// Cliques mais próximos que isso viram um trecho só (sem sair e entrar de novo).
        public var mergeGap = 1.5
        public var scale = 2.0
        public init() {}
    }

    /// Trechos de zoom a partir dos cliques.
    public static func segments(clicks: [ClickEvent], duration: Double, options: Options = .init()) -> [ZoomSegment] {
        var out: [ZoomSegment] = []
        for c in clicks.sorted(by: { $0.t < $1.t }) {
            let s = max(0, c.t - options.lead), e = min(duration, c.t + options.hold)
            if var last = out.last, s <= last.end + options.mergeGap {
                last.end = max(last.end, e); out[out.count - 1] = last
            } else {
                out.append(ZoomSegment(start: s, end: e, scale: options.scale))
            }
        }
        return out
    }
}

/// Caminho da câmera quadro a quadro.
///
/// Alvo: dentro de um trecho, escala do trecho e centro no cursor, mas só quando o cursor sai
/// da zona central do recorte (zona morta), o que evita a câmera "seguir cada tremida".
/// O alvo passa por molas criticamente amortecidas (sem ultrapassar nem balançar).
public struct CameraPath: Sendable {
    public struct Tuning: Sendable {
        /// Frequência natural das molas (rad/s). ~6 → acomoda em ~0,8 s.
        public var panOmega = 6.0
        public var zoomOmega = 5.0
        /// Fração do recorte (de cada lado do centro) em que o cursor pode andar sem mover a câmera.
        public var deadZone = 0.25
        public init() {}
    }

    public let fps: Double
    public let states: [CameraState]

    public init(segments: [ZoomSegment], cursor: [CursorSample], duration: Double, fps: Double, tuning: Tuning = .init()) {
        self.fps = fps
        let n = max(1, Int((duration * fps).rounded()))
        let dt = 1 / fps
        var zoom = SpringSimulator(stiffness: tuning.zoomOmega * tuning.zoomOmega, damping: 2 * tuning.zoomOmega, mass: 1)
        var pan = Spring2D(stiffness: tuning.panOmega * tuning.panOmega, damping: 2 * tuning.panOmega, mass: 1)
        zoom.reset(position: 1); pan.reset(x: 0.5, y: 0.5)
        var target = (x: 0.5, y: 0.5)
        var ci = 0
        var states: [CameraState] = []
        states.reserveCapacity(n)
        for i in 0..<n {
            let t = Double(i) * dt
            while ci + 1 < cursor.count, cursor[ci + 1].t <= t { ci += 1 }
            let cur = cursor.isEmpty ? (x: 0.5, y: 0.5) : (x: cursor[ci].x, y: cursor[ci].y)
            let seg = segments.first { $0.start <= t && t < $0.end }
            let targetScale = seg?.scale ?? 1

            if seg != nil {
                // Zona morta medida no recorte atual.
                let half = 0.5 / max(zoom.currentPosition, 1)
                let dz = half * 2 * tuning.deadZone
                if abs(cur.x - target.x) > dz { target.x = cur.x - (cur.x > target.x ? dz : -dz) }
                if abs(cur.y - target.y) > dz { target.y = cur.y - (cur.y > target.y ? dz : -dz) }
                if zoom.currentPosition < 1.05 { target = cur }   // entrando: mira direto no cursor
            } else {
                target = (0.5, 0.5)
            }
            let s = zoom.step(toward: targetScale, deltaTime: dt).position
            // O centro fica onde o recorte cabe no quadro (com a escala desejada, para não bater na borda depois).
            let h = 0.5 / max(targetScale, 1)
            let tx = min(max(target.x, h), 1 - h), ty = min(max(target.y, h), 1 - h)
            let p = pan.step(towardX: tx, y: ty, deltaTime: dt)
            let hs = 0.5 / max(s, 1)
            states.append(CameraState(scale: max(1, s), cx: min(max(p.x, hs), 1 - hs), cy: min(max(p.y, hs), 1 - hs)))
        }
        self.states = states
    }

    public func state(atFrame i: Int) -> CameraState { states.isEmpty ? .identity : states[min(max(i, 0), states.count - 1)] }

    /// Medidas de conforto: maior velocidade de panorâmica (larguras de recorte por segundo),
    /// maior variação de escala por segundo e se a escala ultrapassou o alvo (balanço).
    public func comfort(segments: [ZoomSegment]) -> (maxPanSpeed: Double, maxZoomRate: Double, maxOvershoot: Double) {
        var pan = 0.0, zr = 0.0, over = 0.0
        let maxScale = segments.map(\.scale).max() ?? 1
        for i in 1..<max(1, states.count) {
            let a = states[i - 1], b = states[i]
            let d = hypot(b.cx - a.cx, b.cy - a.cy) * fps
            pan = max(pan, d * b.scale)          // em larguras do recorte visível
            zr = max(zr, abs(b.scale - a.scale) * fps)
            over = max(over, b.scale - maxScale)
        }
        return (pan, zr, max(0, over))
    }
}
