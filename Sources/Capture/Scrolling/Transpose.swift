import Accelerate
import CoreGraphics

/// Rolagem horizontal = rolagem vertical com x e y trocados: transpomos cada quadro, o motor
/// vertical junta, e transpomos o resultado de volta. Barras laterais fixas viram "cabeçalho".
public enum ScrollAxis: String, Sendable, CaseIterable {
    case vertical, horizontal
}

public enum Transpose {
    /// Espelha a imagem na diagonal principal: pixel (x, y) → (y, x).
    public static func image(_ img: CGImage) -> CGImage? {
        let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32,
                                          colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))!
        guard var src = try? vImage_Buffer(cgImage: img, format: format) else { return nil }
        defer { src.free() }
        guard var rot = try? vImage_Buffer(width: img.height, height: img.width, bitsPerPixel: 32) else { return nil }
        defer { rot.free() }
        var bg: [UInt8] = [0, 0, 0, 0]
        // 90° anti-horário leva (x, y) → (y, W-1-x); o espelho vertical desfaz o W-1-x.
        guard vImageRotate90_ARGB8888(&src, &rot, UInt8(kRotate90DegreesCounterClockwise), &bg, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        guard var out = try? vImage_Buffer(width: img.height, height: img.width, bitsPerPixel: 32) else { return nil }
        defer { out.free() }
        guard vImageVerticalReflect_ARGB8888(&rot, &out, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return try? out.createCGImage(format: format)
    }
}
