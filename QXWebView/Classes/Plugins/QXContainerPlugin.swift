import UIKit

/// 容器能力：返回历史、状态栏文字颜色和键盘。
final class QXContainerPlugin: JDBridgeBasePlugin {
    weak var controller: QXWebViewController?
    private var last: Int?

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "canGoBack":
            callback.onSuccess(["canGoBack": controller?.webView?.canGoBack() ?? false])
        case "hideKeyboard":
            controller?.viewIfLoaded?.endEditing(true)
            callback.onSuccess(["success": true])
        case "setStatusBarStyle":
            let styles: [String: UIStatusBarStyle?] = ["dark": .darkContent, "light": .lightContent, "default": nil]
            guard let name = params?["style"] as? String, let style = styles[name] else {
                callback.onFail(QXBridgeError.invalidParams("参数无效"))
                return true
            }
            // 宿主关闭了按页面控制状态栏时，设置不会生效。
            guard Bundle.main.object(forInfoDictionaryKey: "UIViewControllerBasedStatusBarAppearance") as? Bool != false,
                  let controller = controller else {
                callback.onFail(QXBridgeError.make(.unsupported, message: "宿主未开启按页面控制状态栏"))
                return true
            }
            controller.statusBarStyleOverride = style
            callback.onSuccess(["success": true])
        case "subscribeKeyboardHeight":
            let height = last ?? currentHeight()
            if last == nil {
                NotificationCenter.default.addObserver(self, selector: #selector(change(_:)),
                    name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
                NotificationCenter.default.addObserver(self, selector: #selector(change(_:)),
                    name: UIResponder.keyboardWillHideNotification, object: nil)
            }
            last = height
            callback.onSuccess(["subscribed": true, "state": snapshot(height)])
        case "unsubscribeKeyboardHeight":
            stopKeyboard()
            callback.onSuccess(["subscribed": false])
        default:
            return false
        }
        return true
    }

    private func snapshot(_ height: Int) -> [String: Any] {
        ["isVisible": height > 0, "height": height]
    }

    // 高度从窗口底部算起，已包含底部安全区，与安卓、鸿蒙一致。
    private func height(of frame: CGRect, in window: UIWindow) -> Int {
        guard !frame.isEmpty else { return 0 }
        return Int(max(0, window.bounds.maxY - frame.minY).rounded())
    }

    // 订阅时键盘可能已经弹出。iOS 15 起可直接读取，更早的系统从下一次变化开始通知。
    private func currentHeight() -> Int {
        guard #available(iOS 15.0, *), let view = controller?.viewIfLoaded, let window = view.window else { return 0 }
        let guide = view.keyboardLayoutGuide
        view.layoutIfNeeded()
        let value = height(of: view.convert(guide.layoutFrame, to: window), in: window)
        return CGFloat(value) > window.safeAreaInsets.bottom + 1 ? value : 0
    }

    @objc private func change(_ notification: Notification) {
        guard let last = last else { return }
        var current = 0
        // 页面不在窗口上时，键盘属于其他页面。
        if notification.name != UIResponder.keyboardWillHideNotification, let window = controller?.viewIfLoaded?.window,
           let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            current = height(of: window.convert(frame, from: nil), in: window)
        }
        guard current != last else { return }
        self.last = current
        var event = snapshot(current)
        event["eventName"] = "onKeyboardHeightChange"
        controller?.webView?.jsBridgeManager.sendPageEvent(plugin: "QXContainerPlugin", params: event)
    }

    private func stopKeyboard() {
        guard last != nil else { return }
        last = nil
        NotificationCenter.default.removeObserver(self)
    }

    func resetPage() {
        stopKeyboard()
        controller?.statusBarStyleOverride = nil
    }

    deinit { stopKeyboard() }
}
