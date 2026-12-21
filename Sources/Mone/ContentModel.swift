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
    /// 每次唤出面板递增，用于重置横向滚动位置。
    @Published var boardSession = 0
    @Published var showClearConfirm = false
    @Published var showClearTabConfirm = false
    @Published var tab: BoardTab = .all
    @Published var draggingCategoryID: UUID?
    @Published var draggingItemID: UUID?
    @Published var dropTargetCategoryID: UUID?
    @Published var dropFlashCategoryID: UUID?
    @Published var dropTargetBuiltin: BuiltinTab?
    @Published var editingItemID: UUID?
    @Published var editingName = ""
    @Published private(set) var hiddenBuiltinTabs: Set<BuiltinTab>

    private static let hiddenTabsKey = "mone.hiddenBuiltinTabs"

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.hiddenTabsKey) ?? []
        hiddenBuiltinTabs = Set(stored.compactMap(BuiltinTab.init(rawValue:)))
    }

    func clearDragState() {
        draggingCategoryID = nil
        draggingItemID = nil
        dropTargetCategoryID = nil
        dropTargetBuiltin = nil
    }

    func flashDrop(categoryID: UUID) {
        dropFlashCategoryID = categoryID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            if self?.dropFlashCategoryID == categoryID {
                self?.dropFlashCategoryID = nil
            }
        }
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

    /// 每次打开面板 / 切换标签时，光标固定到当前列表第一项（最新）。
    func selectFirstItem(in store: HistoryStore) {
        selectedItemID = filteredItems(from: store).first?.id
    }

    func moveSelection(by delta: Int, in store: HistoryStore) {
        let items = filteredItems(from: store)
        guard !items.isEmpty else {
            selectedItemID = nil
            return
        }
        // 无有效选中时从第一项起算，避免旧逻辑在按 ← 时跳到最后一项。
        guard let selectedItemID,
              let index = items.firstIndex(where: { $0.id == selectedItemID }) else {
            self.selectedItemID = items.first?.id
            return
        }
        let next = min(max(0, index + delta), items.count - 1)
        self.selectedItemID = items[next].id
    }

    func selectedItem(in store: HistoryStore) -> ClipItem? {
        guard let selectedItemID else { return nil }
        return store.items.first(where: { $0.id == selectedItemID })
    }

    func currentTabTitle(categories: [ClipCategory]) -> String {
        switch tab {
        case .all: return "全部"
        case .pinned: return "常用"
        case .temp: return "临时"
        case .category(let id):
            return categories.first(where: { $0.id == id })?.name ?? "当前标签"
        }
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
        selectFirstItem(in: store)
    }

    private func persistHiddenTabs() {
        UserDefaults.standard.set(hiddenBuiltinTabs.map(\.rawValue), forKey: Self.hiddenTabsKey)
    }
}
