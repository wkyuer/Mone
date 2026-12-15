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

@MainActor
final class ContentModel: ObservableObject {
    @Published var query = ""
    @Published var isSearching = false
    @Published var copiedID: UUID?
    @Published var selectedItemID: UUID?
    @Published var showClearConfirm = false
    @Published var tab: BoardTab = .all
    @Published var draggingCategoryID: UUID?
    @Published var draggingItemID: UUID?
    @Published var dropTargetCategoryID: UUID?
    @Published var editingItemID: UUID?
    @Published var editingName = ""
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

    func filteredItems(from store: HistoryStore) -> [ClipItem] {
        var result = store.items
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

    func ensureSelection(in store: HistoryStore) {
        let items = filteredItems(from: store)
        if let selectedItemID, items.contains(where: { $0.id == selectedItemID }) {
            return
        }
        selectedItemID = items.first?.id
    }

    func moveSelection(by delta: Int, in store: HistoryStore) {
        let items = filteredItems(from: store)
        guard !items.isEmpty else {
            selectedItemID = nil
            return
        }
        guard let selectedItemID,
              let index = items.firstIndex(where: { $0.id == selectedItemID }) else {
            self.selectedItemID = delta < 0 ? items.last?.id : items.first?.id
            return
        }
        let next = min(max(0, index + delta), items.count - 1)
        self.selectedItemID = items[next].id
    }

    func selectedItem(in store: HistoryStore) -> ClipItem? {
        guard let selectedItemID else { return nil }
        return store.items.first(where: { $0.id == selectedItemID })
    }

    func visibleTabs(categories: [ClipCategory]) -> [BoardTab] {
        var tabs: [BoardTab] = [.all]
        if !hiddenBuiltinTabs.contains(.pinned) {
            tabs.append(.pinned)
        }
        if !hiddenBuiltinTabs.contains(.temp) {
            tabs.append(.temp)
        }
        tabs.append(contentsOf: categories.map { .category($0.id) })
        return tabs
    }

    func moveTab(by delta: Int, categories: [ClipCategory], store: HistoryStore) {
        let tabs = visibleTabs(categories: categories)
        guard tabs.count > 1 else { return }
        let current = tabs.firstIndex(of: tab) ?? 0
        let count = tabs.count
        let next = (current + delta % count + count) % count
        tab = tabs[next]
        ensureSelection(in: store)
    }

    private func persistHiddenTabs() {
        UserDefaults.standard.set(hiddenBuiltinTabs.map(\.rawValue), forKey: Self.hiddenTabsKey)
    }
}
