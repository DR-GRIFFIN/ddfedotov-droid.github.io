// Запросы к серверу Джарвиса на oldmac: POST /api/ask с текстом и (если есть) снимком с очков.

import Foundation
import UIKit

struct JarvisReply {
    let text: String
    let tools: [String]
}

enum JarvisError: LocalizedError {
    case notConfigured
    case server(String)
    case unreachable

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Укажите адрес сервера и ключ доступа в настройках."
        case .server(let message): return message
        case .unreachable: return "Сервер Джарвиса недоступен. Проверьте, что oldmac включён."
        }
    }
}

final class JarvisClient {
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 90
        return URLSession(configuration: config)
    }()

    func ask(_ text: String, photo: UIImage?) async throws -> JarvisReply {
        guard Settings.isConfigured,
              let base = URL(string: Settings.serverURL.hasPrefix("http") ? Settings.serverURL : "https://" + Settings.serverURL)
        else { throw JarvisError.notConfigured }

        var body: [String: Any] = ["text": text, "source": "glasses"]
        if let photo, let jpeg = Self.prepare(photo) {
            body["files"] = [["name": "glasses.jpg", "mime": "image/jpeg", "data": jpeg.base64EncodedString()]]
        }

        var request = URLRequest(url: base.appendingPathComponent("api/ask"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(Settings.accessKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw JarvisError.unreachable
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let reply = json["reply"] as? String else {
            throw JarvisError.server(json["error"] as? String ?? "Ошибка сервера (\(status)).")
        }
        return JarvisReply(text: reply, tools: json["tools"] as? [String] ?? [])
    }

    /// Уменьшает снимок до 1568 px по длинной стороне: этого хватает Claude, и запрос летит быстрее.
    static func prepare(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 1568
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}
