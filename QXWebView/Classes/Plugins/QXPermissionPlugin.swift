import AVFoundation
import CoreBluetooth
import CoreLocation
import Photos
import UIKit

final class QXPermissionPlugin: JDBridgeBasePlugin {
    private var operations: [UUID: PermissionOperation] = [:]

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        guard action == "checkPermission" || action == "requestPermission" else {
            return false
        }
        guard let name = params?["permission"] as? String,
              ["camera", "album", "location", "bluetooth"].contains(name) else {
            callback.onFail(QXBridgeError.invalidParams("无效的 permission"))
            return true
        }
        let request = action == "requestPermission"
        if request && operations.values.contains(where: { $0.request }) {
            callback.onFail(QXBridgeError.make(.failure, message: "已有权限申请进行中"))
            return true
        }
        let id = UUID()
        let operation = PermissionOperation(name, request: request) { [weak self] result in
            guard self?.operations.removeValue(forKey: id) != nil else { return }
            switch result {
            case .success(let payload): callback.onSuccess(payload)
            case .failure(let error): callback.onFail(error)
            }
        }
        operations[id] = operation
        operation.start()
        return true
    }

    func resetPage() { operations.removeAll() }
}

/// 每次调用独立持有系统对象，页面释放后回调自动失效。所有结果在主线程交付。
private final class PermissionOperation: NSObject, CLLocationManagerDelegate, CBCentralManagerDelegate {
    private let name: String
    let request: Bool
    private let finish: (Result<[String: Any], NSError>) -> Void
    private var location: CLLocationManager?
    private var central: CBCentralManager?

    init(_ name: String, request: Bool, finish: @escaping (Result<[String: Any], NSError>) -> Void) {
        self.name = name
        self.request = request
        self.finish = finish
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + (request ? 120 : 5)) { [weak self] in
            guard let self = self else { return }
            self.finish(.failure(QXBridgeError.make(.timeout, message: self.request ? "权限申请超时" : "权限查询超时")))
        }
        switch name {
        case "camera": camera()
        case "album": album()
        case "location":
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let enabled = CLLocationManager.locationServicesEnabled()
                DispatchQueue.main.async { self?.checkLocation(enabled) }
            }
        case "bluetooth": bluetooth()
        default: break
        }
    }

    private func reply(_ status: String, _ service: String = "notApplicable") {
        finish(.success(["permission": name, "status": status, "serviceStatus": service,
                         "granted": ["authorized", "limited", "notRequired"].contains(status)]))
    }

    private func configured(_ key: String) -> Bool {
        let usage = Bundle.main.object(forInfoDictionaryKey: key) as? String
        guard usage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            finish(.failure(QXBridgeError.make(.unsupported, message: "宿主未配置权限说明")))
            return false
        }
        return true
    }

    private func camera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: reply("authorized")
        case .denied: reply("denied")
        case .restricted: reply("restricted")
        case .notDetermined:
            guard request else { reply("notDetermined"); return }
            guard configured("NSCameraUsageDescription") else { return }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async { self?.reply(granted ? "authorized" : "denied") }
            }
        @unknown default: reply("unknown")
        }
    }

    private func album() {
        let status: PHAuthorizationStatus
        if #available(iOS 14, *) { status = PHPhotoLibrary.authorizationStatus(for: .readWrite) }
        else { status = PHPhotoLibrary.authorizationStatus() }
        guard request && status == .notDetermined else { replyAlbum(status); return }
        guard configured("NSPhotoLibraryUsageDescription") else { return }
        let handler: (PHAuthorizationStatus) -> Void = { [weak self] value in
            DispatchQueue.main.async { self?.replyAlbum(value) }
        }
        if #available(iOS 14, *) { PHPhotoLibrary.requestAuthorization(for: .readWrite, handler: handler) }
        else { PHPhotoLibrary.requestAuthorization(handler) }
    }

    private func replyAlbum(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: reply("authorized")
        case .limited: reply("limited")
        case .notDetermined: reply("notDetermined")
        case .denied: reply("denied")
        case .restricted: reply("restricted")
        @unknown default: reply("unknown")
        }
    }

    private func checkLocation(_ enabled: Bool) {
        let manager = CLLocationManager()
        location = manager
        let status: CLAuthorizationStatus
        if #available(iOS 14, *) { status = manager.authorizationStatus }
        else { status = CLLocationManager.authorizationStatus() }
        if request && enabled && status == .notDetermined {
            guard configured("NSLocationWhenInUseUsageDescription") else { return }
            manager.delegate = self
            manager.requestWhenInUseAuthorization()
        } else {
            replyLocation(status, enabled: enabled)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if #available(iOS 14, *), manager.authorizationStatus != .notDetermined {
            replyLocation(manager.authorizationStatus, enabled: true)
        }
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        if #available(iOS 14, *) { return }
        if status != .notDetermined { replyLocation(status, enabled: true) }
    }

    private func replyLocation(_ status: CLAuthorizationStatus, enabled: Bool) {
        let service = enabled ? "enabled" : "disabled"
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            if #available(iOS 14, *), location?.accuracyAuthorization == .reducedAccuracy {
                reply("limited", service)
            } else { reply("authorized", service) }
        case .denied: reply(enabled ? "denied" : "unknown", service)
        case .restricted: reply("restricted", service)
        case .notDetermined: reply("notDetermined", service)
        @unknown default: reply("unknown", service)
        }
    }

    private func bluetooth() {
        switch QXBleUtils.checkBluetoothPermission() {
        case .denied: reply("denied", "unknown"); return
        case .restricted: reply("restricted", "unknown"); return
        case .notDetermined where !request: reply("notDetermined", "unknown"); return
        default: break
        }
        guard configured("NSBluetoothAlwaysUsageDescription") else { return }
        central = CBCentralManager(delegate: self, queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central else { return }
        switch manager.state {
        case .poweredOn: reply("authorized", "enabled")
        case .poweredOff: reply("authorized", "disabled")
        case .unsupported: reply("unsupported", "unknown")
        case .unauthorized:
            let status = QXBleUtils.checkBluetoothPermission()
            if status != .notDetermined { reply(status == .restricted ? "restricted" : "denied", "unknown") }
        default: break
        }
    }
}
