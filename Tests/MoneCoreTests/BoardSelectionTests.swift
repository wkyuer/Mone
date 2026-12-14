import Foundation
import Testing
@testable import MoneCore

struct BoardSelectionTests {
    private let ids = [
        UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    ]

    @Test
    func emptyListClearsSelection() {
        #expect(BoardSelection.step(selectedID: ids[0], ids: [], delta: 1) == nil)
        #expect(BoardSelection.step(selectedID: nil, ids: [], delta: -1) == nil)
    }

    @Test
    func missingSelectionStartsAtTheEndYouMoveToward() {
        #expect(BoardSelection.step(selectedID: nil, ids: ids, delta: 1) == ids[0])
        #expect(BoardSelection.step(selectedID: nil, ids: ids, delta: -1) == ids[2])
        let missing = UUID(uuidString: "00000000-0000-0000-0000-000000000099")!
        #expect(BoardSelection.step(selectedID: missing, ids: ids, delta: 1) == ids[0])
    }

    @Test
    func movesAndStopsAtTheEnds() {
        #expect(BoardSelection.step(selectedID: ids[0], ids: ids, delta: 1) == ids[1])
        #expect(BoardSelection.step(selectedID: ids[1], ids: ids, delta: -1) == ids[0])
        #expect(BoardSelection.step(selectedID: ids[0], ids: ids, delta: -1) == ids[0])
        #expect(BoardSelection.step(selectedID: ids[2], ids: ids, delta: 1) == ids[2])
        #expect(BoardSelection.step(selectedID: ids[0], ids: ids, delta: 5) == ids[2])
    }
}
