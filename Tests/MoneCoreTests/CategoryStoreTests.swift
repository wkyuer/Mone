import Foundation
import Testing
@testable import MoneCore

@Suite(.serialized)
struct CategoryStoreTests {
    @Test @MainActor
    func addsAndPersists() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoneCatTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = CategoryStore(directory: directory)
        let created = store.add(name: " git ")
        #expect(created?.name == "git")
        #expect(created?.colorHex == CategoryStore.palette[0])

        let reloaded = CategoryStore(directory: directory)
        #expect(reloaded.categories.count == 1)
        #expect(reloaded.categories.first?.id == created?.id)
    }

    @Test @MainActor
    func rejectsEmptyName() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoneCatTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = CategoryStore(directory: directory)
        #expect(store.add(name: "   ") == nil)
        #expect(store.categories.isEmpty)
    }

    @Test @MainActor
    func historyAssignAndTouch() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoneCatTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(directory: directory)
        store.addText("tagged")
        let item = store.items[0]
        let categoryID = UUID()

        store.assign(categoryID: categoryID, to: item)
        #expect(store.items[0].categoryID == categoryID)

        store.touch(item)
        store.touch(item)
        #expect(store.items[0].usage == 2)

        store.clearCategory(categoryID)
        #expect(store.items[0].categoryID == nil)
    }
}
