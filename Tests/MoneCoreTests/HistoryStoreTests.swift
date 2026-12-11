import Foundation
import Testing
@testable import MoneCore

private func makeTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("MoneTests-\(UUID().uuidString)", isDirectory: true)
}

@Suite(.serialized)
struct HistoryStoreTests {
    @Test @MainActor
    func dedupesAndMovesToTop() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(directory: directory)
        store.addText("alpha")
        store.addText("beta")
        store.addText("alpha")

        #expect(store.items.count == 2)
        #expect(store.items.first?.text == "alpha")
    }

    @Test @MainActor
    func persistsAcrossReload() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(directory: directory)
        store.addText("persisted")

        let reloaded = HistoryStore(directory: directory)
        #expect(reloaded.items.count == 1)
        #expect(reloaded.items.first?.text == "persisted")
    }

    @Test @MainActor
    func pinSurvivesTrim() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(directory: directory)
        store.addText("pinned")
        if let item = store.items.first {
            store.togglePin(item)
        }
        for index in 0..<450 {
            store.addText("item-\(index)")
        }

        #expect(store.items.contains { $0.text == "pinned" && $0.isPinned })
        #expect(store.items.count <= 400)
    }
}
