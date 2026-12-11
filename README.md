# Mone

Mone 是一个原生 macOS 菜单栏剪贴板管理器：按下快捷键，屏幕底部滑出全宽面板，浏览、搜索、分类、置顶历史内容，并可在局域网内多台 Mac 之间加密同步剪贴板。

<p align="center">
  <img src="assets/AppIcon-1024.png" width="160" alt="Mone 图标">
</p>

## 功能

- **剪贴板历史**：自动记录文本与图片，重复内容去重，置顶常用记录。
- **快捷面板**：全局快捷键（默认 `⌘⇧V`，可自定义）唤起底部全宽面板；`Esc` 关闭，滚轮横向滚动，不抢走当前应用焦点。
- **搜索与分类**：即时搜索历史；自定义分类，支持预设 / 自定义颜色。
- **自动粘贴**：选中记录后自动向原应用发送 `⌘V`（需要辅助功能权限）。
- **历史保留策略**：按天 / 周 / 个月 / 年 / 永久保留，超期自动清理，置顶记录不受影响；支持一键删除全部历史。
- **局域网同步**：同一同步码的设备自动发现并互传剪贴板（文本与图片），传输内容使用 AES-GCM 加密。
- **纯本地存储**：历史与分类只保存在本机，不上传任何服务器。

## 系统要求

- macOS 14 Sonoma 及以上
- Swift 5.9+ 工具链（仅安装 Xcode Command Line Tools 也可构建）
- 本地网络权限（用于局域网同步）
- 辅助功能权限（仅自动粘贴功能需要）

## 构建与安装

```bash
# 在项目根目录执行
bash scripts/build-app.sh

# 安装到 /Applications
ditto dist/Mone.app /Applications/Mone.app
open /Applications/Mone.app
```

构建脚本会执行 `swift build -c release`，打包 `dist/Mone.app` 并使用 ad-hoc 签名。

> 由于使用 ad-hoc 签名，每次重新构建后系统会将其视为新的应用，需要在
> 系统设置 → 隐私与安全性 → 辅助功能 中重新添加 Mone，自动粘贴才能继续工作。

## 使用

1. 启动后 Mone 常驻菜单栏（不在 Dock 显示）。
2. 按 `⌘⇧V` 唤起面板，点击任意卡片即可复制并自动粘贴到之前的应用。
3. 卡片右键菜单可置顶、移动到分类、删除。
4. 面板右上角 `…` 菜单可新建分类、打开设置、清空未置顶记录、退出。
5. 在 设置 → 剪贴板 中可修改全局快捷键、设置历史保留时长、删除全部历史。

## 局域网同步

1. 在两台 Mac 的 设置 → 局域网剪贴板同步 中填入相同的同步码（8 位字符），并点击「应用」。
2. 两台设备处于同一局域网后会自动发现对方，状态区显示已连接设备。
3. 之后任意一端复制文本或图片，另一端会自动写入剪贴板。

同步基于 Bonjour（`_qclip._tcp`）发现设备，使用同步码派生的密钥进行 AES-GCM 加密传输。

## 项目结构

```
.
├── Package.swift              # SwiftPM 配置（Mone 可执行目标 + MoneCore 库）
├── Sources
│   ├── Mone                   # App 层：NSApplication、面板、SwiftUI 界面
│   │   ├── main.swift
│   │   ├── AppDelegate.swift  # 菜单栏、面板、热键、设置窗口
│   │   ├── AppSettings.swift
│   │   ├── ContentModel.swift
│   │   ├── ContentView.swift
│   │   ├── SettingsView.swift
│   │   └── HotKeyManager.swift
│   └── MoneCore               # 核心逻辑（可独立测试）
│       ├── Models.swift
│       ├── ClipboardMonitor.swift
│       ├── HistoryStore.swift
│       ├── CategoryStore.swift
│       └── LanSync.swift
├── Tests/MoneCoreTests        # 核心逻辑单元测试
├── Resources/Info.plist       # LSUIElement 菜单栏应用配置
├── assets                     # 应用图标及 iconset
├── scripts/build-app.sh       # 构建并打包 dist/Mone.app
└── dist                       # 构建产物（未纳入版本库）
```

## 数据存储

| 内容 | 位置 |
| --- | --- |
| 剪贴板历史 | `~/Library/Application Support/Mone/history.json` |
| 图片文件 | `~/Library/Application Support/Mone/images/` |
| 分类 | `~/Library/Application Support/Mone/categories.json` |
| 偏好设置 | `UserDefaults`（域 `com.local.qclip`） |

## 测试

```bash
swift test
```

> 在仅安装 Command Line Tools 的环境中，swift-testing 宏插件可能无法加载导致测试无法运行；完整 Xcode 环境下可正常执行。

## 技术栈

- SwiftUI + AppKit（非激活式 `NSPanel`）
- Carbon `RegisterEventHotKey` 全局快捷键
- `NSPasteboard` 剪贴板监听（PNG / TIFF / 文件图片多级回退）
- Network.framework（NWListener / NWBrowser）局域网发现与传输
- CryptoKit AES-GCM 加密同步数据
