import Foundation
import Network

/// NWPathMonitor 启动时的 currentPath 可能尚未更新，首次查询等首个回调。
final class QXNetworkPlugin: JDBridgeBasePlugin {
    weak var container: JDWebViewContainer?
    private var monitor: NWPathMonitor?
    private var lastType: String?
    private var subscribed = false
    private var pending: [(subscribe: Bool, callback: JDBridgeCallBack)] = []

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "getNetworkStatus", "subscribeNetworkStatus":
            let watch = action == "subscribeNetworkStatus"
            if let type = lastType {
                if watch { subscribed = true }
                reply(callback, watch, type)
            } else {
                pending.append((watch, callback))
                start()
            }
        case "unsubscribeNetworkStatus":
            subscribed = false
            let cancelled = pending.filter { $0.subscribe }
            pending.removeAll { $0.subscribe }
            cancelled.forEach { $0.callback.onFail(QXBridgeError.make(.cancelled, message: "订阅已取消")) }
            if pending.isEmpty { resetPage() }
            callback.onSuccess(["subscribed": false])
        default:
            return false
        }
        return true
    }

    private func start() {
        guard monitor == nil else { return }
        let observer = NWPathMonitor()
        monitor = observer
        observer.pathUpdateHandler = { [weak self, weak observer] path in
            guard let self = self, let observer = observer, self.monitor === observer else { return }
            let type: String
            if path.status != .satisfied { type = "none" }
            else if path.usesInterfaceType(.wifi) { type = "wifi" }
            else if path.usesInterfaceType(.cellular) { type = "cellular" }
            else if path.usesInterfaceType(.wiredEthernet) { type = "ethernet" }
            else { type = "other" }

            let previous = self.lastType
            self.lastType = type
            let requests = self.pending
            self.pending.removeAll()
            for request in requests {
                if request.subscribe { self.subscribed = true }
                self.reply(request.callback, request.subscribe, type)
            }
            if !self.subscribed {
                self.resetPage()
            } else if previous != nil && previous != type {
                var event = self.state(type)
                event["eventName"] = "onNetworkStatusChange"
                self.container?.jsBridgeManager.sendPageEvent(plugin: "QXNetworkPlugin", params: event)
            }
        }
        observer.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak observer] in
            guard let self = self, let observer = observer, self.monitor === observer, self.lastType == nil else { return }
            let requests = self.pending
            self.resetPage()
            requests.forEach { $0.callback.onFail(QXBridgeError.make(.timeout, message: "网络状态查询超时")) }
        }
    }

    private func state(_ type: String) -> [String: Any] {
        ["networkType": type, "isConnected": type != "none"]
    }

    private func reply(_ callback: JDBridgeCallBack, _ watch: Bool, _ type: String) {
        if watch { callback.onSuccess(["subscribed": true, "state": state(type)]) }
        else { callback.onSuccess(state(type)) }
    }

    func resetPage() {
        monitor?.cancel()
        monitor = nil
        subscribed = false
        lastType = nil
        pending.removeAll()
    }

    deinit { monitor?.cancel() }
}
