import Foundation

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

    private func persistHiddenTabs() {
        UserDefaults.standard.set(hiddenBuiltinTabs.map(\.rawValue), forKey: Self.hiddenTabsKey)
    }
}
