import CoreImage
import CoreImage.CIFilterBuiltins

enum ColorAdjuster {
    static func apply(_ a: Adjustments, to input: CGImage) throws -> CGImage {
        // Los valores se limitan por si la IA se sale del rango.
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Float { Float(min(max(v, lo), hi)) }
        let original = CIImage(cgImage: input)

        let exposure = CIFilter.exposureAdjust()
        exposure.inputImage = original
        exposure.ev = clamp(a.exposure, -1, 1)

        let tone = CIFilter.highlightShadowAdjust()
        tone.inputImage = exposure.outputImage
        tone.shadowAmount = clamp(a.shadows, 0, 0.7)
        tone.highlightAmount = clamp(a.highlights, 0.5, 1)

        let color = CIFilter.colorControls()
        color.inputImage = tone.outputImage
        color.contrast = clamp(a.contrast, 0.85, 1.2)
        color.saturation = clamp(a.saturation, 0.8, 1.25)

        let temperature = CIFilter.temperatureAndTint()
        temperature.inputImage = color.outputImage
        temperature.neutral = CIVector(x: 6500 + CGFloat(clamp(a.warmth, -1, 1)) * 1200, y: 0)
        temperature.targetNeutral = CIVector(x: 6500, y: 0)

        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = temperature.outputImage
        sharpen.sharpness = clamp(a.sharpness, 0, 0.6)

        guard let output = sharpen.outputImage,
              let result = CIContext().createCGImage(output, from: original.extent) else {
            throw AppError("No se pudieron aplicar los ajustes.")
        }
        return result
    }
}
