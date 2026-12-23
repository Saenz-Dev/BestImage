import CoreImage
import CoreML

/// Super-resolución en el propio iPhone con Real-ESRGAN.
/// El modelo recibe 512×512 y devuelve 2048×2048, así que la foto se procesa por mosaicos.
final class Upscaler {
    private let tile = 512
    private let margin = 32               // solapamiento para que no se noten las uniones
    private let modelScale = 4
    static let maxOutputPixels = 50_000_000  // límite para no quedarse sin memoria

    private let context = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Mayor factor (≤ el pedido) que cabe en memoria para esta foto.
    static func allowedScale(width: Int, height: Int, requested: Int) -> Int {
        var s = requested
        while s > 1 && width * height * s * s > maxOutputPixels { s /= 2 }
        return s
    }

    func upscale(_ input: CGImage, scale: Int, progress: @escaping (Double) -> Void) throws -> CGImage {
        guard input.width * input.height * scale * scale <= Self.maxOutputPixels else {
            throw AppError("La foto es demasiado grande para procesarla en el teléfono.")
        }
        guard let url = Bundle.main.url(forResource: "RealESRGAN_x4", withExtension: "mlmodelc") else {
            throw AppError("Falta el modelo RealESRGAN_x4 en la app.")
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let model = try MLModel(contentsOf: url, configuration: config)

        guard let canvas = CGContext(data: nil,
                                     width: input.width * scale, height: input.height * scale,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw AppError("No hay memoria suficiente.")
        }
        canvas.interpolationQuality = .high

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, tile, tile, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let pixelBuffer = buffer else { throw AppError("No se pudo preparar la imagen.") }

        // clampedToExtent repite los bordes cuando un mosaico se sale de la foto.
        let source = CIImage(cgImage: input).clampedToExtent()
        let core = tile - 2 * margin
        let columns = (input.width + core - 1) / core
        let rows = (input.height + core - 1) / core

        for row in 0..<rows {
            for column in 0..<columns {
                try Task.checkCancellation()
                try autoreleasepool {
                    let x = column * core, y = row * core
                    let w = min(core, input.width - x), h = min(core, input.height - y)

                    let rect = CGRect(x: x - margin, y: y - margin, width: tile, height: tile)
                    let piece = source.cropped(to: rect)
                        .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                    context.render(piece, to: pixelBuffer,
                                   bounds: CGRect(x: 0, y: 0, width: tile, height: tile),
                                   colorSpace: colorSpace)

                    let features = try MLDictionaryFeatureProvider(
                        dictionary: ["input": MLFeatureValue(pixelBuffer: pixelBuffer)])
                    let result = try model.prediction(from: features)
                    guard let output = result.featureValue(for: "activation_out")?.imageBufferValue else {
                        throw AppError("El modelo no devolvió una imagen.")
                    }
                    let outputImage = CIImage(cvPixelBuffer: output)

                    // Core Image y CGContext usan el mismo origen (abajo a la izquierda).
                    let useful = CGRect(x: margin * modelScale, y: margin * modelScale,
                                        width: w * modelScale, height: h * modelScale)
                    guard let cg = context.createCGImage(outputImage, from: useful) else {
                        throw AppError("No se pudo leer el resultado.")
                    }
                    canvas.draw(cg, in: CGRect(x: x * scale, y: y * scale,
                                               width: w * scale, height: h * scale))
                }
                progress(Double(row * columns + column + 1) / Double(rows * columns))
            }
        }
        guard let image = canvas.makeImage() else { throw AppError("No se pudo crear la foto final.") }
        return image
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
