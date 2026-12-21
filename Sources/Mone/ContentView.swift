import AppKit
import ApplicationServices
import MoneCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var model: ContentModel
    @ObservedObject var store: HistoryStore
    @ObservedObject var sync: LanSync
    @ObservedObject var categories: CategoryStore

    var onCopy: (ClipItem) -> Void
    var onOpenSettings: () -> Void
    var onClear: () -> Void
    var onQuit: () -> Void
    var onCreateCategory: () -> Void
    var onEditCategoryColor: (ClipCategory) -> Void

    private let cardWidth: CGFloat = 206
    private let cardHeight: CGFloat = 196

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().opacity(0.4)
            board
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 18,
                style: .continuous
            )
            .fill(Color(nsColor: .windowBackgroundColor))
        )
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 18,
                style: .continuous
            )
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 18,
                style: .continuous
            )
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .alert("清空临时记录？", isPresented: Binding(
            get: { model.showClearConfirm },
            set: { model.showClearConfirm = $0 }
        )) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { onClear() }
        } message: {
            Text("常用内容和标签内的条目会保留。")
        }
        .alert("清空「\(model.currentTabTitle(categories: categories.categories))」？", isPresented: Binding(
            get: { model.showClearTabConfirm },
            set: { model.showClearTabConfirm = $0 }
        )) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { clearCurrentTab() }
        } message: {
            Text("将删除该标签下的全部条目，标签本身会保留。")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            HStack(spacing: 10) {
                if model.isSearching {
                    searchField
                    closeSearchButton
                } else {
                    searchButton
                }
                tabsRow
                newCategoryButton
            }
            .animation(.easeInOut(duration: 0.14), value: model.isSearching)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if !AXIsProcessTrusted() {
                    accessibilityHint
                }
                syncIndicator
                moreMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var tabsRow: some View {
        HStack(spacing: 8) {
            tabPill(for: .all, title: "全部", color: Color(nsColor: .secondaryLabelColor))
            if !model.hiddenBuiltinTabs.contains(.pinned) {
                tabPill(
                    for: .pinned,
                    title: "常用",
                    color: Color(hex: "#F2994A"),
                    dropHighlighted: model.draggingItemID != nil && model.dropTargetBuiltin == .pinned
                )
                    .contextMenu {
                        Button("清空当前标签…") {
                            model.tab = .pinned
                            model.showClearTabConfirm = true
                        }
                        Button("删除标签", role: .destructive) { model.hideBuiltinTab(.pinned) }
                    }
                    .onDrop(
                        of: [.text],
                        delegate: BuiltinDropDelegate(target: .pinned, history: store, model: model)
                    )
            }
            if !model.hiddenBuiltinTabs.contains(.temp) {
                tabPill(
                    for: .temp,
                    title: "临时",
                    color: Color(hex: "#EB5757"),
                    dropHighlighted: model.draggingItemID != nil && model.dropTargetBuiltin == .temp
                )
                    .contextMenu {
                        Button("清空当前标签…") {
                            model.tab = .temp
                            model.showClearTabConfirm = true
                        }
                        Button("删除标签", role: .destructive) { model.hideBuiltinTab(.temp) }
                    }
                    .onDrop(
                        of: [.text],
                        delegate: BuiltinDropDelegate(target: .temp, history: store, model: model)
                    )
            }
            ForEach(categories.categories) { category in
                tabPill(
                    for: .category(category.id),
                    title: category.name,
                    color: Color(hex: category.colorHex),
                    dropHighlighted: model.draggingItemID != nil && model.dropTargetCategoryID == category.id,
                    dropSucceeded: model.dropFlashCategoryID == category.id,
                    draggedSelf: model.draggingCategoryID == category.id
                )
                    .contextMenu {
                        Menu("修改颜色") {
                            ForEach(CategoryStore.colorOptions) { option in
                                Button(option.hex.caseInsensitiveCompare(category.colorHex) == .orderedSame ? "✓ \(option.name)" : option.name) {
                                    categories.setColor(hex: option.hex, for: category)
                                }
                            }
                            Divider()
                            Button("自定义颜色…") { onEditCategoryColor(category) }
                        }
                        Button("清空当前标签…") {
                            model.tab = .category(category.id)
                            model.showClearTabConfirm = true
                        }
                        Button("删除分类", role: .destructive) {
                            categories.delete(category)
                            store.clearCategory(category.id)
                            if model.tab == .category(category.id) {
                                model.tab = .all
                            }
                        }
                    }
                    .onDrag {
                        model.draggingCategoryID = category.id
                        model.draggingItemID = nil
                        model.dropTargetCategoryID = nil
                        model.dropTargetBuiltin = nil
                        return NSItemProvider(object: category.id.uuidString as NSString)
                    }
                    .onDrop(
                        of: [.text],
                        delegate: CategoryDropDelegate(
                            targetID: category.id,
                            store: categories,
                            history: store,
                            model: model
                        )
                    )
                    .help("拖动可调整分类顺序，也可把卡片拖到这里")
            }
        }
        .padding(.vertical, 2)
        .lineLimit(1)
    }

    private var newCategoryButton: some View {
        Button(action: onCreateCategory) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help("新建分类")
    }

    private var moreMenu: some View {
        Menu {
            Button("新建分类…") { onCreateCategory() }
            Button("设置…") { onOpenSettings() }
            Divider()
            if !model.hiddenBuiltinTabs.isEmpty {
                ForEach(BuiltinTab.allCases.filter { model.hiddenBuiltinTabs.contains($0) }) { builtin in
                    Button("恢复「\(builtin.title)」标签") { model.restoreBuiltinTab(builtin) }
                }
                Divider()
            }
            if model.tab != .all {
                Button("清空当前标签…") { model.showClearTabConfirm = true }
            }
            Button("清空临时记录…") { model.showClearConfirm = true }
            Divider()
            Button("退出 Mone") { onQuit() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多")
    }

    private var searchButton: some View {
        Button { model.isSearching = true } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help("搜索")
    }

    private var closeSearchButton: some View {
        Button {
            model.query = ""
            model.isSearching = false
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help("关闭搜索")
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            FocusedSearchField(text: Binding(
                get: { model.query },
                set: { model.query = $0 }
            ))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(width: 190)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func tabPill(for tab: BoardTab,
                         title: String,
                         color: Color,
                         dropHighlighted: Bool = false,
                         dropSucceeded: Bool = false,
                         draggedSelf: Bool = false) -> some View {
        let selected = model.tab == tab
        let emphasized = selected || dropHighlighted || dropSucceeded
        let dimmed = (model.draggingItemID != nil && !dropHighlighted && !dropSucceeded) || draggedSelf
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11, weight: dropHighlighted || dropSucceeded ? .semibold : .regular))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(
                dropSucceeded ? color.opacity(0.34)
                : (dropHighlighted ? color.opacity(0.26) : (selected ? color.opacity(0.16) : Color.clear))
            )
        )
        .overlay(
            Capsule().strokeBorder(
                dropSucceeded ? color.opacity(0.95)
                : (dropHighlighted ? color.opacity(0.85) : (selected ? color.opacity(0.35) : Color.clear)),
                lineWidth: dropHighlighted || dropSucceeded ? 1.5 : 1
            )
        )
        .contentShape(Capsule())
        .onTapGesture { model.tab = tab }
        .foregroundStyle(emphasized ? Color.primary : Color.secondary)
        .opacity(dimmed ? 0.48 : 1)
        .scaleEffect(dropSucceeded ? 1.16 : (dropHighlighted ? 1.1 : 1))
        .shadow(
            color: dropHighlighted || dropSucceeded ? color.opacity(0.42) : .clear,
            radius: dropHighlighted || dropSucceeded ? 8 : 0,
            y: dropHighlighted || dropSucceeded ? 1 : 0
        )
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: dropHighlighted)
        .animation(.spring(response: 0.28, dampingFraction: 0.62), value: dropSucceeded)
        .animation(.easeInOut(duration: 0.16), value: model.draggingItemID)
        .accessibilityAddTraits(.isButton)
    }

    private var syncIndicator: some View {
        Circle()
            .fill(syncColor)
            .frame(width: 7, height: 7)
            .help(syncText)
    }

    private var accessibilityHint: some View {
        Button {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
        .help("未开启辅助功能权限，选中内容后不会自动粘贴。点此前往授权。")
    }

    private var syncText: String {
        if !sync.isRunning {
            return "局域网同步未开启"
        }
        if sync.connectedPeers.isEmpty {
            return "同步已开启，等待其他 Mac"
        }
        return "已连接 \(sync.connectedPeers.count) 台设备"
    }

    private var syncColor: Color {
        if !sync.isRunning { return .secondary.opacity(0.4) }
        return sync.connectedPeers.isEmpty ? .orange : .green
    }

    // MARK: - Board

    private var filteredItems: [ClipItem] {
        model.filteredItems(from: store)
    }

    private var board: some View {
        Group {
            if filteredItems.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(filteredItems) { item in
                                card(item)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                    // 换 session 时重建，避免沿用上次滚到很旧位置的偏移。
                    .id(model.boardSession)
                    .onAppear {
                        scrollToSelection(proxy: proxy, anchor: .leading)
                    }
                    .onChange(of: model.boardSession) { _, _ in
                        scrollToSelection(proxy: proxy, anchor: .leading)
                    }
                    .onChange(of: model.selectedItemID) { _, id in
                        guard id != nil else { return }
                        scrollToSelection(proxy: proxy, anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onChange(of: model.tab) { _, _ in model.selectFirstItem(in: store) }
        .onChange(of: model.query) { _, _ in model.selectFirstItem(in: store) }
        .onChange(of: store.items) { _, _ in model.ensureSelection(in: store) }
    }

    private func scrollToSelection(proxy: ScrollViewProxy, anchor: UnitPoint) {
        guard let id = model.selectedItemID else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(store.items.isEmpty ? "还没有剪贴板记录" : "这个分类里还没有内容")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(store.items.isEmpty ? "复制文字或图片后会出现在这里" : "复制内容或右键卡片移入分类")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Card

    private func card(_ item: ClipItem) -> some View {
        VStack(spacing: 0) {
            cardHeader(item)
            cardBody(item)
            cardFooter(item)
        }
        .frame(width: cardWidth, height: cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorderColor(for: item), lineWidth: cardBorderWidth(for: item))
        )
        .shadow(
            color: .black.opacity(model.draggingItemID == item.id ? 0.18 : 0.07),
            radius: model.draggingItemID == item.id ? 10 : 3,
            x: 0,
            y: model.draggingItemID == item.id ? 4 : 1
        )
        .scaleEffect(model.draggingItemID == item.id ? 0.94 : 1)
        .opacity(model.draggingItemID == item.id ? 0.55 : 1)
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: model.draggingItemID)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contextMenu { contextMenu(for: item) }
        .onDrag {
            model.draggingItemID = item.id
            model.draggingCategoryID = nil
            model.dropTargetCategoryID = nil
            model.dropTargetBuiltin = nil
            return NSItemProvider(object: item.id.uuidString as NSString)
        } preview: {
            dragPreview(item)
        }
        .help(tooltip(for: item))
    }

    private func dragPreview(_ item: ClipItem) -> some View {
        VStack(spacing: 0) {
            cardHeader(item)
            cardBody(item)
            cardFooter(item)
        }
        .frame(width: cardWidth, height: cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
        .scaleEffect(0.92)
    }

    private func cardHeader(_ item: ClipItem) -> some View {
        HStack(spacing: 6) {
            if model.editingItemID == item.id {
                InlineNameField(
                    text: $model.editingName,
                    onCommit: { commitRename(item) },
                    onCancel: { model.editingItemID = nil }
                )
                .frame(width: 112, height: 16)
                .padding(.horizontal, 4)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.white.opacity(0.22))
                )
            } else {
                Button {
                    beginRename(item)
                } label: {
                    Text(item.customName ?? (item.kind == .text ? "文本" : "图片"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 128, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击修改名字")
            }
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer(minLength: 0)
            Menu {
                contextMenu(for: item)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(headerColor(for: item))
    }

    private func cardBody(_ item: ClipItem) -> some View {
        Group {
            if item.kind == .image {
                if let data = store.imageData(for: item),
                   let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: cardWidth, height: cardHeight - 52)
                        .clipped()
                        .drawingGroup()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "photo")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                        Text("图片无法预览")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text(item.text ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            }
        }
        .frame(width: cardWidth, height: cardHeight - 52)
        .clipped()
        .background(Color(nsColor: .textBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture {
            guard model.editingItemID == nil else { return }
            model.selectedItemID = item.id
            copy(item)
        }
    }

    private func cardFooter(_ item: ClipItem) -> some View {
        HStack(spacing: 4) {
            Text(item.kind == .text ? "\(item.characterCount) 个字符" : "图片")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text("\(item.usage)")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Color.primary.opacity(0.03))
        .contentShape(Rectangle())
        .onTapGesture {
            guard model.editingItemID == nil, model.draggingItemID == nil else { return }
            model.selectedItemID = item.id
            copy(item)
        }
    }

    @ViewBuilder
    private func contextMenu(for item: ClipItem) -> some View {
        Button("复制") { copy(item) }
        Button(item.isPinned ? "取消常用" : "添加到常用") { store.togglePin(item) }
        Menu("移动到分类") {
            Button("无分类") { store.assign(categoryID: nil, to: item) }
            ForEach(categories.categories) { category in
                Button(category.name) { store.assign(categoryID: category.id, to: item) }
            }
        }
        Divider()
        Button("删除", role: .destructive) { store.delete(item) }
    }

    private func headerColor(for item: ClipItem) -> Color {
        if let id = item.categoryID,
           let category = categories.categories.first(where: { $0.id == id }) {
            return Color(hex: category.colorHex)
        }
        return item.kind == .text ? Color(hex: "#2F80ED") : Color(hex: "#9B51E0")
    }

    private func cardBorderColor(for item: ClipItem) -> Color {
        if model.selectedItemID == item.id || model.copiedID == item.id {
            return Color(hex: "#2F80ED")
        }
        return Color.primary.opacity(0.06)
    }

    private func cardBorderWidth(for item: ClipItem) -> CGFloat {
        (model.selectedItemID == item.id || model.copiedID == item.id) ? 2 : 1
    }

    private func tooltip(for item: ClipItem) -> String {
        let time = Self.relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date())
        if let source = item.sourceDevice, !source.isEmpty {
            return "\(time) · 来自 \(source)"
        }
        return time
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private func copy(_ item: ClipItem) {
        flushActiveRename()
        onCopy(item)
        model.copiedID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if model.copiedID == item.id {
                model.copiedID = nil
            }
        }
    }

    private func beginRename(_ item: ClipItem) {
        flushActiveRename()
        model.selectedItemID = item.id
        model.editingName = item.customName ?? (item.kind == .text ? "文本" : "图片")
        model.editingItemID = item.id
    }

    private func commitRename(_ item: ClipItem) {
        guard model.editingItemID == item.id else { return }
        store.rename(item, to: model.editingName)
        model.editingItemID = nil
    }

    private func clearCurrentTab() {
        switch model.tab {
        case .all:
            return
        case .pinned:
            store.clearPinned()
        case .temp:
            store.clearUnpinned()
        case .category(let id):
            store.clearItems(in: id)
        }
        model.selectFirstItem(in: store)
    }

    private func flushActiveRename() {
        guard let id = model.editingItemID else { return }
        if let item = store.items.first(where: { $0.id == id }) {
            store.rename(item, to: model.editingName)
        }
        model.editingItemID = nil
    }
}

private struct CategoryDropDelegate: DropDelegate {
    let targetID: UUID
    let store: CategoryStore
    let history: HistoryStore
    let model: ContentModel

    func validateDrop(info: DropInfo) -> Bool {
        model.draggingItemID != nil || model.draggingCategoryID != nil
    }

    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            if model.draggingItemID != nil {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                    model.dropTargetCategoryID = targetID
                    model.dropTargetBuiltin = nil
                }
                return
            }
            guard let source = model.draggingCategoryID, source != targetID else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                store.move(source, to: targetID)
            }
        }
    }

    func dropExited(info: DropInfo) {
        MainActor.assumeIsolated {
            if model.dropTargetCategoryID == targetID {
                withAnimation(.easeOut(duration: 0.12)) {
                    model.dropTargetCategoryID = nil
                }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            let itemID = model.draggingItemID
            if let itemID, let item = history.items.first(where: { $0.id == itemID }) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    history.assign(categoryID: targetID, to: item)
                }
                model.flashDrop(categoryID: targetID)
            }
            withAnimation(.easeOut(duration: 0.16)) {
                model.clearDragState()
            }
        }
        return true
    }
}

private struct BuiltinDropDelegate: DropDelegate {
    let target: BuiltinTab
    let history: HistoryStore
    let model: ContentModel

    func validateDrop(info: DropInfo) -> Bool {
        model.draggingItemID != nil
    }

    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            guard model.draggingItemID != nil else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                model.dropTargetBuiltin = target
                model.dropTargetCategoryID = nil
            }
        }
    }

    func dropExited(info: DropInfo) {
        MainActor.assumeIsolated {
            if model.dropTargetBuiltin == target {
                withAnimation(.easeOut(duration: 0.12)) {
                    model.dropTargetBuiltin = nil
                }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            let itemID = model.draggingItemID
            if let itemID, let item = history.items.first(where: { $0.id == itemID }) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    switch target {
                    case .pinned:
                        if !item.isPinned {
                            history.togglePin(item)
                        }
                    case .temp:
                        if item.isPinned {
                            history.togglePin(item)
                        }
                        if item.categoryID != nil {
                            history.assign(categoryID: nil, to: item)
                        }
                    }
                }
            }
            withAnimation(.easeOut(duration: 0.16)) {
                model.clearDragState()
            }
        }
        return true
    }
}

private struct InlineNameField: NSViewRepresentable {
    @Binding var text: String
    var onCommit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onCommit: onCommit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = InlineTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.textColor = .white
        field.placeholderString = "文本"
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    /// 非激活面板里点击头部即编辑，需要自己把窗口设为 key 并接管第一响应者。
    private final class InlineTextField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeKey()
                window.makeFirstResponder(self)
                self.currentEditor()?.selectAll(nil)
            }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            window?.makeFirstResponder(self)
            super.mouseDown(with: event)
        }
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let text: Binding<String>
        private let onCommit: () -> Void
        private let onCancel: () -> Void
        private var finished = false

        init(text: Binding<String>, onCommit: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.text = text
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                finished = true
                onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                finished = true
                onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !finished else { return }
            finished = true
            onCommit()
        }
    }
}

private struct FocusedSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.placeholderString = "搜索"
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async {
            field.window?.makeKey()
            field.window?.makeFirstResponder(field)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}
