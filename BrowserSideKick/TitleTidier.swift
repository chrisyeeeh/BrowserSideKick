import Foundation
import FoundationModels

/// Arc-style "Tidy Titles": shortens saved tab names with the on-device Apple Intelligence model.
@MainActor
final class TitleTidier {
    @Generable
    struct TidyTitle {
        @Guide(description: "A short, clear name for the saved tab: usually 1 to 4 words, at most 40 characters.")
        var title: String
    }

    private static let instructions = """
    You rename saved browser tabs so a sidebar is easy to scan, like Arc's Tidy Titles.
    Keep the words that identify this specific page: document names, project names, people, ticket IDs, years, versions.
    Drop site names, product suffixes, separators, notification counts and boilerplate
    (e.g. "- Google Docs", "| Confluence", "(3)", "Inbox -", "Home").
    If the title is only a site name, use the site's name. Keep the original language. Never add quotes.
    Examples:
    "Q4 Planning Doc - Google Docs" -> "Q4 Planning"
    "(12) Inbox - chris@example.com - Gmail" -> "Gmail"
    "PROJ-1423: Fix login redirect loop - Jira" -> "PROJ-1423 Login Redirect"
    "Engineering Onboarding Guide - Engineering - Confluence" -> "Eng Onboarding Guide"
    "GitHub - apple/swift: The Swift Programming Language" -> "apple/swift"
    """

    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    private var queue: [(id: UUID, title: String, url: String)] = []
    private var running = false
    private let apply: (UUID, String) -> Void

    /// `apply` receives the item id and its new title.
    init(apply: @escaping (UUID, String) -> Void) {
        self.apply = apply
    }

    func enqueue(id: UUID, title: String, url: String) {
        guard Self.isAvailable else { return }
        queue.removeAll { $0.id == id }
        queue.append((id, title, url))
        guard !running else { return }
        running = true
        Task { await drain() }
    }

    /// One request at a time: the on-device model serializes anyway, and this keeps memory flat
    /// when tidying a whole space.
    private func drain() async {
        defer { running = false }
        while !queue.isEmpty {
            let job = queue.removeFirst()
            if let title = await tidy(title: job.title, url: job.url) { apply(job.id, title) }
        }
    }

    private func tidy(title: String, url: String) async -> String? {
        let session = LanguageModelSession(instructions: Self.instructions)
        let host = URL(string: url)?.shortHost ?? ""
        do {
            let response = try await session.respond(
                to: "Page title: \(title)\nSite: \(host)",
                generating: TidyTitle.self,
                options: GenerationOptions(temperature: 0.2)
            )
            let t = response.content.title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
            return t.isEmpty || t.count > 60 ? nil : t
        } catch {
            return nil
        }
    }
}
