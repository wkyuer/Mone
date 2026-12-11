import Foundation
import Testing
@testable import MoneCore

// Bonjour 发现需要本地网络权限；在无 GUI 的测试进程里会被系统拦下，
// 因此默认跳过，设置 QCLIP_LAN_TEST=1 时在有权限的终端里运行。
private var lanTestEnabled: Bool {
    ProcessInfo.processInfo.environment["QCLIP_LAN_TEST"] == "1"
}

@Suite(.serialized)
struct LanSyncTests {
    @Test @MainActor
    func discoversPeerAndDeliversEncryptedClip() async throws {
        guard lanTestEnabled else { return }
        let code = "TEST\(Int.random(in: 1000...9999))"
        let settingsA = SyncSettings(enabled: true, code: code, deviceName: "MoneTestA")
        let settingsB = SyncSettings(enabled: true, code: code, deviceName: "MoneTestB")
        let a = LanSync(deviceID: "test-a-\(UUID().uuidString)", settings: settingsA)
        let b = LanSync(deviceID: "test-b-\(UUID().uuidString)", settings: settingsB)
        defer {
            a.stop()
            b.stop()
        }

        a.start()
        b.start()

        let connected = await waitUntil(timeout: 15) {
            !a.connectedPeers.isEmpty && !b.connectedPeers.isEmpty
        }
        #expect(connected, "两台实例应在 15 秒内通过 Bonjour 互相发现并连接")
        guard connected else { return }

        var received: WireClip?
        b.onClip = { clip in received = clip }

        a.broadcast(
            WireClip(
                kind: .text,
                text: "hello-sync",
                sourceDevice: "MoneTestA",
                hash: ClipHash.text("hello-sync")
            )
        )

        let delivered = await waitUntil(timeout: 5) { received != nil }
        #expect(delivered, "加密的剪贴板消息应在 5 秒内送达")
        #expect(received?.text == "hello-sync")
    }

    @Test @MainActor
    func refusesDifferentGroupCode() async throws {
        guard lanTestEnabled else { return }
        let a = LanSync(
            deviceID: "test-a-\(UUID().uuidString)",
            settings: SyncSettings(enabled: true, code: "GROUPAAA", deviceName: "MoneTestA")
        )
        let b = LanSync(
            deviceID: "test-b-\(UUID().uuidString)",
            settings: SyncSettings(enabled: true, code: "GROUPBBB", deviceName: "MoneTestB")
        )
        defer {
            a.stop()
            b.stop()
        }

        a.start()
        b.start()

        let connected = await waitUntil(timeout: 6) {
            !a.connectedPeers.isEmpty || !b.connectedPeers.isEmpty
        }
        #expect(!connected, "配对码不同的设备不应互相连接")
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return condition()
    }
}
