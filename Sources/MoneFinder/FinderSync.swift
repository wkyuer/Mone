import Cocoa
import FinderSync

final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        // 全盘监控，任何文件夹右键都能出现菜单。
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForContainer || menuKind == .contextualMenuForItems else {
            return nil
        }

        let options = menuOptions
        guard options.newFile || options.terminal else { return nil }

        let menu = NSMenu(title: "")
        if options.newFile {
            let newFile = menu.addItem(withTitle: "新建文件", action: #selector(newFileHere(_:)), keyEquivalent: "")
            newFile.target = self
        }
        if options.terminal {
            let terminal = menu.addItem(withTitle: "进入 iTerm2 命令行", action: #selector(openTerminalHere(_:)), keyEquivalent: "")
            terminal.target = self
        }
        return menu
    }

    // 主应用把菜单开关写进扩展自己的容器。
    private var menuOptions: (newFile: Bool, terminal: Bool) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/mone-finder.json")
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Bool] else {
            return (true, true)
        }
        return (json["newFile"] ?? true, json["terminal"] ?? true)
    }

    @objc private func newFileHere(_ sender: Any?) {
        send("newfile")
    }

    @objc private func openTerminalHere(_ sender: Any?) {
        send("terminal")
    }

    // 扩展在沙盒内运行，文件操作交给主应用执行。
    private func send(_ command: String) {
        let controller = FIFinderSyncController.default()
        var components = URLComponents()
        components.scheme = "mone"
        components.host = command
        var query = [URLQueryItem]()
        if let targeted = controller.targetedURL() {
            query.append(URLQueryItem(name: "targeted", value: targeted.path))
        }
        if let selected = controller.selectedItemURLs(), selected.count == 1 {
            query.append(URLQueryItem(name: "selected", value: selected[0].path))
        }
        components.queryItems = query
        guard let url = components.url else { return }
        NSWorkspace.shared.open(url)
    }
}
