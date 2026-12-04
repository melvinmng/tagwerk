import Foundation

/// The layout of a GitHub Project as the board needs it (#355): the fields with the colours of their options, the iterations, and the
/// views with their layout, column field and visible fields.
public struct ProjectBoardConfig: Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public let id: String
        public let name: String
        /// The colour as GitHub spells it ("BLUE"); `nil` for an iteration.
        public let color: String?

        public init(id: String, name: String, color: String? = nil) {
            self.id = id
            self.name = name
            self.color = color
        }
    }

    public struct Field: Sendable, Equatable {
        public let id: String
        public let name: String
        /// `ProjectV2FieldType` as GitHub spells it, e.g. "SINGLE_SELECT". An unknown value stays as it is.
        public let dataType: String
        /// Options of a single-select field or the open iterations of an iteration field, in the order of GitHub.
        public let options: [Option]

        public init(id: String, name: String, dataType: String, options: [Option] = []) {
            self.id = id
            self.name = name
            self.dataType = dataType
            self.options = options
        }
    }

    public struct View: Sendable, Equatable {
        public let number: Int
        public let name: String
        /// `ProjectV2ViewLayout` as GitHub spells it ("BOARD_LAYOUT", "TABLE_LAYOUT", "ROADMAP_LAYOUT"). An unknown value stays as it is.
        public let layout: String
        /// The field the columns of a board view are grouped by; `nil` when the view has none.
        public let columnFieldID: String?
        /// The visible fields of the view in its order.
        public let fieldIDs: [String]

        public init(number: Int, name: String, layout: String, columnFieldID: String? = nil, fieldIDs: [String] = []) {
            self.number = number
            self.name = name
            self.layout = layout
            self.columnFieldID = columnFieldID
            self.fieldIDs = fieldIDs
        }

        public var isBoard: Bool { layout == ProjectBoardConfig.boardLayout }
    }

    public static let boardLayout = "BOARD_LAYOUT"

    /// The signed-in user may change items of the project (`viewerCanUpdate`).
    public let canWrite: Bool
    public let fields: [Field]
    public let views: [View]

    public init(canWrite: Bool, fields: [Field], views: [View]) {
        self.canWrite = canWrite
        self.fields = fields
        self.views = views
    }

    /// The board view with the lowest number, or `nil` without one.
    public var boardView: View? { views.filter(\.isBoard).min { $0.number < $1.number } }

    public func field(id: String) -> Field? { fields.first { $0.id == id } }
}

extension ProjectsQuery {
    /// The fields and views of one project; `$id` is the node ID of the project. A project has at most 50 fields; the first 20 views
    /// are read.
    static let projectBoardConfig = """
    query($id: ID!) { node(id: $id) { ... on ProjectV2 {
      viewerCanUpdate
      fields(first: 50) { nodes {
        ... on ProjectV2FieldCommon { id name dataType }
        ... on ProjectV2SingleSelectField { options { id name color } }
        ... on ProjectV2IterationField { configuration { iterations { id title } completedIterations { id title } } }
      } }
      views(first: 20) { nodes {
        id number name layout
        verticalGroupByFields(first: 1) { nodes { ... on ProjectV2FieldCommon { id name dataType } } }
        fields(first: 50) { nodes { ... on ProjectV2FieldCommon { id name dataType } } }
      } }
    } } }
    """

    /// A list whose nodes may be `null` (a node the app may not read) or empty objects (a field type outside the fragments).
    struct SparseNodes<Element: Decodable>: Decodable {
        let nodes: [Element?]
    }

    struct BoardConfigData: Decodable {
        struct Project: Decodable {
            struct Field: Decodable {
                struct Option: Decodable { let id: String; let name: String; let color: String? }
                struct Iteration: Decodable { let id: String; let title: String }
                struct Configuration: Decodable { let iterations: [Iteration]?; let completedIterations: [Iteration]? }
                let id: String?
                let name: String?
                let dataType: String?
                let options: [Option]?
                let configuration: Configuration?
            }

            struct View: Decodable {
                let number: Int?
                let name: String?
                let layout: String?
                let verticalGroupByFields: SparseNodes<Field>?
                let fields: SparseNodes<Field>?
            }

            let viewerCanUpdate: Bool?
            let fields: SparseNodes<Field>
            let views: SparseNodes<View>
        }
        let node: Project?
    }
}

extension GitHubAPI {
    /// The fields and views of the project `projectID` (node ID). Throws `GitHubAPIError`.
    public func projectBoardConfig(projectID: String) async throws -> ProjectBoardConfig {
        let data: ProjectsQuery.BoardConfigData = try await query(
            ProjectsQuery.projectBoardConfig, variables: ["id": projectID], allowPartial: true)
        guard let project = data.node else { throw GitHubAPIError.decoding("missing node") }
        let fields = project.fields.nodes.compactMap { node -> ProjectBoardConfig.Field? in
            guard let node, let id = node.id, let name = node.name, let dataType = node.dataType else { return nil }
            var options = (node.options ?? []).map { ProjectBoardConfig.Option(id: $0.id, name: $0.name, color: $0.color) }
            // Open iterations only: a completed one is no column of the board.
            if let iterations = node.configuration?.iterations {
                options = iterations.map { ProjectBoardConfig.Option(id: $0.id, name: $0.title) }
            }
            return ProjectBoardConfig.Field(id: id, name: name, dataType: dataType, options: options)
        }
        let views = project.views.nodes.compactMap { node -> ProjectBoardConfig.View? in
            guard let node, let number = node.number, let name = node.name, let layout = node.layout else { return nil }
            return ProjectBoardConfig.View(
                number: number, name: name, layout: layout,
                columnFieldID: node.verticalGroupByFields?.nodes.compactMap { $0?.id }.first,
                fieldIDs: node.fields?.nodes.compactMap { $0?.id } ?? [])
        }
        return ProjectBoardConfig(canWrite: project.viewerCanUpdate ?? false, fields: fields, views: views)
    }
}
