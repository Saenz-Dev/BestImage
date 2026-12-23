import SwiftUI
import Photos

@MainActor
final class PhotoModel: ObservableObject {
    @Published var original: UIImage?
    @Published var improved: UIImage?
    @Published var status: String?
    @Published var progress: Double?
    @Published var message = ""
    @Published var isWorking = false

    /// Endereza la foto según su orientación y la deja a escala 1.
    func load(_ image: UIImage) {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        original = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        improved = nil
        message = ""
    }

    func enhance(scale requested: Int, useClaude: Bool, apiKey: String) async {
        guard let input = original?.cgImage else { return }
        isWorking = true
        message = ""
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isWorking = false
            status = nil
            progress = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }

        var notes: [String] = []
        var adjustments: Adjustments?
        if useClaude {
            status = "Claude está analizando la foto…"
            do {
                adjustments = try await ClaudeService.analyze(input, apiKey: apiKey)
            } catch {
                notes.append("Sin ajustes de color: \(error.localizedDescription)")
            }
        }

        let scale = Upscaler.allowedScale(width: input.width, height: input.height, requested: requested)
        if scale != requested { notes.append("Se usó \(scale)× por el tamaño de la foto.") }

        status = "Mejorando la resolución…"
        progress = 0
        let chosen = adjustments
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                var output = try Upscaler().upscale(input, scale: scale) { value in
                    Task { @MainActor in self.progress = value }
                }
                if let chosen { output = try ColorAdjuster.apply(chosen, to: output) }
                return output
            }.value
            improved = UIImage(cgImage: result)
            if let chosen { notes.insert(chosen.explanation, at: 0) }
            notes.append("\(input.width)×\(input.height) → \(result.width)×\(result.height) px")
        } catch {
            notes.append(error.localizedDescription)
        }
        message = notes.joined(separator: "\n")
    }

    func save() async {
        guard let data = improved?.jpegData(compressionQuality: 0.95) else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            message = "Guardada en Fotos ✓"
        } catch {
            message = "No se pudo guardar. Revisa el permiso de Fotos en Ajustes."
        }
    }
}
