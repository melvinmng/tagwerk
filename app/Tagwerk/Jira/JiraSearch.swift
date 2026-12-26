import SwiftUI
import TagwerkCore

struct JiraTargetResults: View {
    @Environment(AppEnvironment.self) private var environment
    let model: SearchModel
    let create: (NewTaskDestination) -> Void

    var body: some View {
        Section {
            ForEach(model.visibleJiraTargets) { scope in
                let destination = NewTaskDestination(reference: scope.reference)
                Button {
                    environment.closeSearch()
                    environment.showProjectProgress(scope.reference)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(SearchTexts.highlighted(scope.title, ranges: model.query?.ranges(in: scope.title) ?? []))
                            Text(verbatim: "Jira · \(scope.kind.heading)").font(.caption).foregroundStyle(.secondaryText)
                        }
                    } icon: {
                        Image(systemName: "rectangle.3.group")
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .modifier(SearchNewIssueEntry(name: destination.isAvailable(in: environment.taskList) ? destination.actionName : nil) {
                    create(destination)
                })
            }
            if model.visibleJiraTargets.count < model.jiraTargets.count {
                Button("Weitere zeigen") { model.moreJiraTargets() }
            }
        } header: {
            Text("Jira · Projekte, Boards und Filter").foregroundStyle(.secondaryText)
        }
    }
}

struct JiraSearchAction: View {
    let model: SearchModel

    var body: some View {
        switch model.jiraState {
        case .idle, .failed:
            if case .failed(let reason) = model.jiraState { Text(reason).foregroundStyle(.redText) }
            Button {
                Task { await model.searchJira() }
            } label: {
                Label("In Jira suchen", systemImage: "magnifyingglass")
            }
            .accessibilityIdentifier("jira.search")
        case .loading:
            ProgressView("Jira wird durchsucht …")
        case .loaded:
            EmptyView()
        }
    }
}

struct JiraIssueResults: View {
    let model: SearchModel
    let open: (TaskItem) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            if model.jiraHits.isEmpty { Text("Keine weiteren Treffer in Jira.").foregroundStyle(.secondaryText) }
            ForEach(model.visibleJiraHits) { issue in
                Button { open(issue) } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: [issue.jiraKey, issue.title].compactMap { $0 }.joined(separator: " "))
                            Text(verbatim: [issue.container.name, issue.statuses.first?.current].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondaryText)
                        }
                    } icon: {
                        Image(systemName: issue.isCompleted ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(.secondaryText)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let url = issue.url {
                        Button("In Jira öffnen", systemImage: "arrow.up.right.square") { openURL(url) }
                        Button("Link kopieren", systemImage: "link") { UIPasteboard.general.url = url }
                    }
                }
            }
            if model.visibleJiraHits.count < model.jiraHits.count {
                Button("Weitere zeigen") { model.moreJiraHits() }
            }
        } header: {
            Text("Jira · Online").foregroundStyle(.secondaryText)
        } footer: {
            Text("Bis zu 100 Vorgänge der verbundenen Instanz, einschließlich abgeschlossener und anderen Personen zugewiesener Vorgänge.")
                .foregroundStyle(.secondaryText)
        }
    }
}
