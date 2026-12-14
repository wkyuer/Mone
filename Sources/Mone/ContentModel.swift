import Foundation
import MoneCore

enum BoardTab: Equatable {
    case all
    case pinned
    case temp
    case category(UUID)
}

enum BuiltinTab: String, CaseIterable, Identifiable {
    case pinned
    case temp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: return "常用"
        case .temp: return "临时"
        }
    }
}

final class ContentModel: ObservableObject {
    @Published var query = ""
    @Published var isSearching = false
    @Published var copiedID: UUID?
    @Published var showClearConfirm = false
    @Published var tab: BoardTab = .all
    @Published var draggingCategoryID: UUID?
    @Published var draggingItemID: UUID?
    @Published var dropTargetCategoryID: UUID?
    @Published var editingItemID: UUID?
    @Published var editingName = ""
    @Published var selectedID: UUID?
    @Published private(set) var hiddenBuiltinTabs: Set<BuiltinTab>

    private static let hiddenTabsKey = "mone.hiddenBuiltinTabs"

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.hiddenTabsKey) ?? []
        hiddenBuiltinTabs = Set(stored.compactMap(BuiltinTab.init(rawValue:)))
    }

    func hideBuiltinTab(_ builtin: BuiltinTab) {
        hiddenBuiltinTabs.insert(builtin)
        persistHiddenTabs()
        if (builtin == .pinned && tab == .pinned) || (builtin == .temp && tab == .temp) {
            tab = .all
        }
    }

    func restoreBuiltinTab(_ builtin: BuiltinTab) {
        hiddenBuiltinTabs.remove(builtin)
        persistHiddenTabs()
    }

    func visibleItems(in items: [ClipItem]) -> [ClipItem] {
        var result = items
        switch tab {
        case .all:
            break
        case .pinned:
            result = result.filter(\.isPinned)
        case .temp:
            result = result.filter { !$0.isPinned && $0.categoryID == nil }
        case .category(let id):
            result = result.filter { $0.categoryID == id }
        }
        guard !query.isEmpty else { return result }
        return result.filter { $0.searchableText.localizedCaseInsensitiveContains(query) }
    }

    func moveSelection(by delta: Int, in items: [ClipItem]) {
        selectedID = BoardSelection.step(
            selectedID: selectedID,
            ids: visibleItems(in: items).map(\.id),
            delta: delta
        )
    }

    private func persistHiddenTabs() {
        UserDefaults.standard.set(hiddenBuiltinTabs.map(\.rawValue), forKey: Self.hiddenTabsKey)
    }
}
