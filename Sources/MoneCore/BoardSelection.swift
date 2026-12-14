import Foundation

/// 面板不抢键盘焦点时，左右方向键在可见卡片之间移动选中项。
public enum BoardSelection {
    public static func step(selectedID: UUID?, ids: [UUID], delta: Int) -> UUID? {
        guard !ids.isEmpty, delta != 0 else {
            guard let selectedID, ids.contains(selectedID) else { return ids.first }
            return selectedID
        }
        guard let selectedID, let index = ids.firstIndex(of: selectedID) else {
            return delta > 0 ? ids.first : ids.last
        }
        let next = index + delta
        if next <= 0 { return ids[0] }
        if next >= ids.count { return ids[ids.count - 1] }
        return ids[next]
    }
}
