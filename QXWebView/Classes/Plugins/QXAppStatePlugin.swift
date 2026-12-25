import UIKit

/// 只监听应用进出后台，权限弹窗、页面跳转不视为进入后台。
final class QXAppStatePlugin: JDBridgeBasePlugin {
    weak var container: JDWebViewContainer?
    private var foreground: Bool?

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        let current = foreground ?? (UIApplication.shared.applicationState != .background)
        switch action {
        case "getAppState":
            callback.onSuccess(snapshot(current))
        case "subscribeAppState":
            if foreground == nil {
                foreground = current
                NotificationCenter.default.addObserver(self, selector: #selector(change(_:)),
                    name: UIApplication.didEnterBackgroundNotification, object: nil)
                NotificationCenter.default.addObserver(self, selector: #selector(change(_:)),
                    name: UIApplication.willEnterForegroundNotification, object: nil)
            }
            callback.onSuccess(["subscribed": true, "state": snapshot(current)])
        case "unsubscribeAppState":
            resetPage()
            callback.onSuccess(["subscribed": false])
        default:
            return false
        }
        return true
    }

    private func snapshot(_ active: Bool) -> [String: Any] {
        ["state": active ? "foreground" : "background", "isForeground": active]
    }

    @objc private func change(_ notification: Notification) {
        let active = notification.name == UIApplication.willEnterForegroundNotification
        guard let last = foreground, last != active else { return }
        foreground = active
        var event = snapshot(active)
        event["eventName"] = "onAppStateChange"
        container?.jsBridgeManager.sendPageEvent(plugin: "QXAppStatePlugin", params: event)
    }

    func resetPage() {
        guard foreground != nil else { return }
        foreground = nil
        NotificationCenter.default.removeObserver(self)
    }

    deinit { resetPage() }
}
