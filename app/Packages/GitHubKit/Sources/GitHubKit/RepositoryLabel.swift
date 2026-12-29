import Foundation
import TagwerkCore

/// GitHub accepted the request but the subsequent read did not confirm the requested membership.
public enum IssueLabelError: Error {
    case unconfirmed(current: TaskItem)
}

public struct RepositoryLabel: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let color: String
    public let description: String?

    public static func filtered(_ labels: [RepositoryLabel], matching search: String) -> [RepositoryLabel] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return labels }
        return labels.filter { label in
            label.name.localizedStandardContains(query) || label.description?.localizedStandardContains(query) == true
        }
    }

    public static func rgb(_ hex: String) -> UInt32? {
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        return UInt32(hex, radix: 16)
    }

    /// Choose the higher contrast of black and white using relative sRGB luminance.
    public static func darkText(on rgb: UInt32) -> Bool {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05)
    }
}

public enum RepositoryLabelChange: Sendable {
    case create(name: String, color: String, description: String)
    case recolor(RepositoryLabel, color: String)
    case delete(RepositoryLabel)
}

extension GitHubAPI {
    func repositoryLabels(_ repository: String) async throws -> [RepositoryLabel] {
        let path = "repos/\(try Self.checked(repository))/labels"
        var labels: [RepositoryLabel] = []
        var ids = Set<Int>()
        for page in 1...100 {
            try Task.checkCancellation()
            let data = try await rest("GET", path, query: [.init(name: "per_page", value: "100"), .init(name: "page", value: String(page))])
            let batch = try JSONDecoder().decode([RepositoryLabel].self, from: data)
            let previous = ids.count
            labels += batch.filter { ids.insert($0.id).inserted }
            if batch.count < 100 { return labels }
            guard ids.count > previous else { break }
        }
        throw GitHubAPIError.decoding("Incomplete label catalog")
    }

    func setIssueLabel(_ label: RepositoryLabel, repository: String, number: Int, selected: Bool) async throws {
        guard number > 0 else { throw GitHubAPIError.invalidRepository }
        let path = "repos/\(try Self.checked(repository))/issues/\(number)/labels"
        if selected {
            try await rest("POST", path, body: ["labels": [label.name]])
        } else {
            // Omitting the name here would clear every label on the issue.
            try await rest("DELETE", path, component: label.name)
        }
    }

    func changeRepositoryLabel(_ change: RepositoryLabelChange, repository: String) async throws {
        let path = "repos/\(try Self.checked(repository))/labels"
        switch change {
        case .create(let name, let color, let description):
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  RepositoryLabel.rgb(color) != nil, description.count <= 100 else { throw GitHubAPIError.http(422) }
            try await rest("POST", path, body: ["name": name, "color": color, "description": description])
        case .recolor(let label, let color):
            guard RepositoryLabel.rgb(color) != nil else { throw GitHubAPIError.http(422) }
            try await rest("PATCH", path, body: ["color": color], component: label.name)
        case .delete(let label):
            try await rest("DELETE", path, component: label.name)
        }
    }
}

extension GitHubTaskProvider {
    public func repositoryLabels(_ repository: String, session: UUID, refresh: Bool = false) async throws -> [RepositoryLabel] {
        guard account == session, login != nil else { throw CancellationError() }
        if !refresh, let cached = labelCatalogs[repository], now().timeIntervalSince(cached.date) < 120 {
            return cached.labels
        }
        let labels = try await api.repositoryLabels(repository)
        try Task.checkCancellation()
        guard account == session else { throw CancellationError() }
        labelCatalogs[repository] = (now(), labels)
        return labels
    }

    public func changeRepositoryLabel(_ change: RepositoryLabelChange, repository: String, session: UUID) async throws -> [RepositoryLabel] {
        guard account == session, login != nil, offlineSince == nil else { throw TaskWriteError.accessDenied }
        switch change {
        case .create: break
        case .recolor(let label, _), .delete(let label):
            let current = try await repositoryLabels(repository, session: session, refresh: true)
            guard current.contains(label) else { throw GitHubAPIError.http(404) }
        }
        try Task.checkCancellation()
        guard account == session else { throw CancellationError() }
        labelCatalogs[repository] = nil
        try await api.changeRepositoryLabel(change, repository: repository)
        return try await repositoryLabels(repository, session: session, refresh: true)
    }
}
