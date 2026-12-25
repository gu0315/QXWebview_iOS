import CoreBluetooth
import Foundation

/// 不使用 QXBleCentralManager，不触碰旧插件的 delegate、连接、缓存和事件。
final class QXBluetoothStatePlugin: JDBridgeBasePlugin, CBCentralManagerDelegate {
    weak var container: JDWebViewContainer?
    private var observer: CBCentralManager?
    private var previous: String?
    private var waiting: [JDBridgeCallBack] = []

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "subscribeBluetoothAdapterState":
            guard QXBleUtils.isBluetoothPermissionAuthorized() else {
                resetPage()
                callback.onFail(QXBridgeError.noPermission("缺少系统权限"))
                return true
            }
            guard QXBluetoothStatePlugin.hasUsageDescription else {
                callback.onFail(QXBridgeError.make(.unsupported, message: "宿主未配置权限说明"))
                return true
            }
            if let previous = previous {
                callback.onSuccess(["subscribed": true, "state": snapshot(previous)])
                return true
            }
            waiting.append(callback)
            if observer == nil {
                let central = CBCentralManager(delegate: self, queue: .main,
                    options: [CBCentralManagerOptionShowPowerAlertKey: false])
                observer = central
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak central] in
                    guard let self = self, let central = central, self.observer === central,
                          self.previous == nil else { return }
                    self.publish("unknown")
                }
            }
        case "unsubscribeBluetoothAdapterState":
            let cancelled = waiting
            resetPage()
            cancelled.forEach { $0.onFail(QXBridgeError.make(.cancelled, message: "订阅已取消")) }
            callback.onSuccess(["subscribed": false])
        default:
            return false
        }
        return true
    }

    static var hasUsageDescription: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String
        return value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === observer else { return }
        switch central.state {
        case .poweredOn: publish("on")
        case .poweredOff: publish("off")
        case .unsupported: publish("unsupported")
        case .unauthorized: publish("unknown")
        default: break
        }
    }

    private func snapshot(_ state: String) -> [String: Any] {
        ["available": state == "on", "state": state]
    }

    private func publish(_ state: String) {
        guard state != previous else { return }
        let initial = previous == nil
        previous = state
        if initial {
            let callbacks = waiting
            waiting.removeAll()
            callbacks.forEach { $0.onSuccess(["subscribed": true, "state": snapshot(state)]) }
        } else {
            var event = snapshot(state)
            event["eventName"] = "onBluetoothAdapterStateChange"
            container?.jsBridgeManager.sendPageEvent(plugin: "QXBluetoothStatePlugin", params: event)
        }
    }

    func resetPage() {
        observer?.delegate = nil
        observer = nil
        previous = nil
        waiting.removeAll()
    }
}
