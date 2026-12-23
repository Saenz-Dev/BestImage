import UIKit

struct Adjustments: Decodable {
    let exposure, contrast, saturation, shadows, highlights, warmth, sharpness: Double
    let explanation: String
}

/// Claude no genera ni redibuja imágenes: mira la foto y recomienda cómo ajustarla.
enum ClaudeService {
    static func analyze(_ image: CGImage, apiKey: String) async throws -> Adjustments {
        // Basta una copia pequeña para juzgar luz y color (menos costo y más rápido).
        let ratio = min(1, 1024 / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }

        let number: [String: Any] = ["type": "number"]
        let keys = ["exposure", "contrast", "saturation", "shadows", "highlights", "warmth", "sharpness"]
        var properties: [String: Any] = Dictionary(uniqueKeysWithValues: keys.map { ($0, number as Any) })
        properties["explanation"] = ["type": "string"]

        let prompt = """
        Eres un editor fotográfico. Recomienda ajustes sutiles y naturales para esta foto.
        Rangos (entre paréntesis, el valor que no cambia nada):
        exposure -1 a 1 (0); contrast 0.85 a 1.2 (1); saturation 0.8 a 1.25 (1);
        shadows 0 a 0.7 (0, aclara sombras); highlights 0.5 a 1 (1, menor recupera luces);
        warmth -1 a 1 (0, positivo es más cálido); sharpness 0 a 0.6 (0).
        explanation: una frase corta en español sobre lo que corriges.
        """
        let body: [String: Any] = [
            "model": "claude-sonnet-5-6",
            "max_tokens": 4000,
            "output_config": ["format": [
                "type": "json_schema",
                "schema": [
                    "type": "object",
                    "properties": properties,
                    "required": keys + ["explanation"],
                    "additionalProperties": false
                ] as [String: Any]
            ] as [String: Any]],
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                 "data": jpeg.base64EncodedString()]],
                    ["type": "text", "text": prompt]
                ]
            ] as [String: Any]]
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw AppError("Claude respondió con error \(status). \(detail.prefix(200))")
        }

        struct Reply: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard let text = reply.content.first(where: { $0.type == "text" })?.text else {
            throw AppError("Claude no devolvió ajustes.")
        }
        return try JSONDecoder().decode(Adjustments.self, from: Data(text.utf8))
    }
}
