import ImageIO
import Photos
import UIKit

final class QXSystemPlugin: JDBridgeBasePlugin {
    weak var presenter: UIViewController?
    private static var screenOwners = Set<UUID>()
    private static var originalIdleTimer = false
    private let owner = UUID()
    private var keepScreenOn = false
    private var visible = false
    private var saveID: UUID?

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "setClipboardData":
            guard let text = validText(params?["data"]) else { return invalid(callback) }
            UIPasteboard.general.string = text
        case "share":
            guard let text = validText(params?["text"]) else { return invalid(callback) }
            guard let vc = presenter, vc.viewIfLoaded?.window != nil,
                  vc.presentedViewController == nil, !vc.isBeingDismissed else {
                callback.onFail(QXBridgeError.make(.failure, message: "当前无法显示分享面板"))
                return true
            }
            let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
            sheet.title = params?["title"] as? String
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = vc.view
                popover.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 1, height: 1)
                popover.permittedArrowDirections = []
            }
            vc.present(sheet, animated: true)
        case "setKeepScreenOn":
            guard let value = params?["keepScreenOn"] as? NSNumber,
                  CFGetTypeID(value) == CFBooleanGetTypeID() else { return invalid(callback) }
            keepScreenOn = value.boolValue
            updateScreen()
        case "saveImageToAlbum":
            guard let value = params?["base64"] as? String, !value.isEmpty,
                  value.utf8.count <= 6990540 else { return invalid(callback) }
            guard saveID == nil else {
                callback.onFail(QXBridgeError.make(.failure, message: "已有图片正在保存"))
                return true
            }
            let id = UUID()
            saveID = id
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let data = Self.decode(value)
                DispatchQueue.main.async {
                    guard let self = self, self.saveID == id else { return }
                    guard let data = data else {
                        self.saveID = nil
                        _ = self.invalid(callback)
                        return
                    }
                    self.writePhoto(data, id: id, callback: callback)
                }
            }
            return true
        default:
            return false
        }
        callback.onSuccess(["success": true])
        return true
    }

    private func invalid(_ callback: JDBridgeCallBack) -> Bool {
        callback.onFail(QXBridgeError.invalidParams("参数无效"))
        return true
    }

    private func validText(_ value: Any?) -> String? {
        guard let text = value as? String, text.utf16.count <= 65536,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    private static func decode(_ value: String) -> Data? {
        let prefix = ["data:image/jpeg;base64,", "data:image/png;base64,"].first { value.hasPrefix($0) }
        let raw = String(value.dropFirst(prefix?.count ?? 0))
        guard let data = Data(base64Encoded: raw), data.count <= 5 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png"].contains(type),
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else { return nil }
        return data
    }

    private func writePhoto(_ data: Data, id: UUID, callback: JDBridgeCallBack) {
        guard let reason = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String,
              !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            saveID = nil
            callback.onFail(QXBridgeError.make(.unsupported, message: "宿主缺少 NSPhotoLibraryAddUsageDescription"))
            return
        }
        // 仅新增照片，不读取相册。iOS 13 由 performChanges 触发新增授权。
        let write: () -> Void = { [weak self] in
            guard self?.saveID == id else { return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }) { success, error in
                DispatchQueue.main.async {
                    guard let self = self, self.saveID == id else { return }
                    self.saveID = nil
                    if success {
                        callback.onSuccess(["success": true])
                    } else if let reason = error as NSError?, reason.domain == PHPhotosErrorDomain,
                              [3310, 3311].contains(reason.code) { // accessRestricted / accessUserDenied，兼容 iOS 13
                        callback.onFail(QXBridgeError.make(.noPermission, message: "没有写入权限"))
                    } else {
                        callback.onFail(QXBridgeError.make(.failure, message: "保存图片失败"))
                    }
                }
            }
        }
        if #available(iOS 14, *) {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
                DispatchQueue.main.async {
                    guard let self = self, self.saveID == id else { return }
                    if status == .authorized || status == .limited {
                        write()
                    } else {
                        self.saveID = nil
                        callback.onFail(QXBridgeError.make(.noPermission, message: "没有写入权限"))
                    }
                }
            }
        } else {
            write()
        }
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        updateScreen()
    }

    // UIApplication 的开关是进程级的。最后一个可见页面退出时恢复宿主原值。
    private func updateScreen() {
        if visible && keepScreenOn {
            if Self.screenOwners.isEmpty {
                Self.originalIdleTimer = UIApplication.shared.isIdleTimerDisabled
                UIApplication.shared.isIdleTimerDisabled = true
            }
            Self.screenOwners.insert(owner)
        } else if Self.screenOwners.remove(owner) != nil && Self.screenOwners.isEmpty {
            UIApplication.shared.isIdleTimerDisabled = Self.originalIdleTimer
        }
    }

    func resetPage() {
        saveID = nil
        keepScreenOn = false
        updateScreen()
    }

    deinit { resetPage() }
}
