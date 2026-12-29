import Foundation
import Testing
@testable import TagwerkCore

struct NoteFolderSearchTests {
    @Test func duplicateNamesKeepTheirPathsIDsAndTreeOrder() throws {
        let home = NoteFolderInfo(id: UUID(), name: "Privat")
        let work = NoteFolderInfo(id: UUID(), name: "Büro", order: 1)
        let first = NoteFolderInfo(id: UUID(), name: "Archiv", parentID: home.id)
        let second = NoteFolderInfo(id: UUID(), name: "Archiv", parentID: work.id)
        let tree = NoteFolderRules.tree([second, work, first, home])

        let hits = try #require(NoteFolderSearch("  ARCH  ").ownMatches(in: tree))
        #expect(hits.map(\.id) == [first.id, second.id])
        #expect(hits.map(\.path) == ["Privat › Archiv", "Büro › Archiv"])
        let parents = [home.id: home, work.id: work]
        #expect(hits.map(\.path) == hits.map { NoteFolderSearch.path($0.node.folder, in: parents) })
        for query in ["buro/arch", " Büro / Archiv ", "Büro › Archiv", "Büro›Archiv"] {
            let pathHits = try #require(NoteFolderSearch(query).ownMatches(in: tree))
            #expect(pathHits.map(\.id) == [second.id])
        }
    }

    @Test func matchingAncestorIncludesDescendantsAtTheirFullPaths() throws {
        let root = NoteFolderInfo(id: UUID(), name: "Studium")
        let project = NoteFolderInfo(id: UUID(), name: "Hausarbeit", parentID: root.id)
        let child = NoteFolderInfo(id: UUID(), name: "Quellen", parentID: project.id)
        let tree = NoteFolderRules.tree([root, project, child])
        let hits = try #require(NoteFolderSearch("Hausarbeit").ownMatches(in: tree))
        #expect(hits.map(\.path) == ["Studium › Hausarbeit", "Studium › Hausarbeit › Quellen"])
    }

    @Test func slashInsideNameRemainsSearchableAndKeepsItsSpelling() throws {
        let parent = NoteFolderInfo(id: UUID(), name: "2025/26")
        let child = NoteFolderInfo(id: UUID(), name: "Archiv", parentID: parent.id)
        let tree = NoteFolderRules.tree([parent, child])
        let hits = try #require(NoteFolderSearch("2025/26/Archiv").ownMatches(in: tree))
        #expect(hits.map(\.path) == ["2025/26 › Archiv"])
    }

    @Test func systemFoldersAndTheirLegacyChildrenStayOutOfSearch() throws {
        let own = NoteFolderInfo(id: UUID(), name: "Archiv")
        var folders = [own]
        for role in NoteFolderRole.allCases {
            let system = NoteFolderInfo(id: UUID(), name: "Archiv \(role.rawValue)", role: role)
            folders.append(system)
            folders.append(NoteFolderInfo(id: UUID(), name: "Archiv", parentID: system.id))
        }
        let tree = NoteFolderRules.tree(folders)
        let hits = try #require(NoteFolderSearch("Archiv").ownMatches(in: tree))
        #expect(hits.map(\.id) == [own.id])
    }

    @Test func clearingQueryRestoresOverviewEvenWhenLastSearchHadNoHits() throws {
        let tree = NoteFolderRules.tree([NoteFolderInfo(id: UUID(), name: "Studium")])
        let hits = try #require(NoteFolderSearch("Literaturliste").ownMatches(in: tree))
        #expect(hits.isEmpty)
        for query in ["", "  \n", " /  / ", " › "] {
            #expect(NoteFolderSearch(query).ownMatches(in: tree) == nil)
        }
    }
}
