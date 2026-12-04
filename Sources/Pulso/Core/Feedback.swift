import Foundation

/// Where testers send feedback during the free test period. Swap `form` for a Google Form or Tally link to collect
/// feedback without a GitHub account.
enum Feedback {
    static let form = "https://github.com/KarolineKS/HealthCheck-/issues/new"

    static func url(version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
                    system: String = ProcessInfo.processInfo.operatingSystemVersionString,
                    model: String = Sys.string("hw.model") ?? "Mac") -> URL? {
        let body = """
        **O que tu tentou fazer?**


        **O que aconteceu?**


        **O que tu esperava, ou o que faria o app melhor?**


        ---
        HealthCheck \(version) · macOS \(system) · \(model)
        """
        var parts = URLComponents(string: form)
        parts?.queryItems = [
            URLQueryItem(name: "title", value: "Feedback: "),
            URLQueryItem(name: "body", value: body),
            URLQueryItem(name: "labels", value: "feedback"),
        ]
        return parts?.url
    }
}
