import AudioToolbox
import ContactsUI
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
    private var shareID: UUID?
    private var brightness: CGFloat?
    private var appActive = true
    private var contactCallback: JDBridgeCallBack?
    private weak var contactPicker: CNContactPickerViewController?

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "setClipboardData":
            guard let text = validText(params?["data"]) else { return invalid(callback) }
            UIPasteboard.general.string = text
        case "share":
            guard let text = validText(params?["text"]) else { return invalid(callback) }
            presentShare(text, title: params?["title"] as? String, callback: callback)
            return true
        case "shareImage":
            guard let value = params?["base64"] as? String, !value.isEmpty,
                  value.utf8.count <= 6990540 else { return invalid(callback) }
            guard shareID == nil else {
                callback.onFail(QXBridgeError.make(.failure, message: "已有图片正在分享"))
                return true
            }
            let id = UUID()
            shareID = id
            let title = params?["title"] as? String
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let image = Self.decode(value).flatMap { UIImage(data: $0) }
                DispatchQueue.main.async {
                    guard let self = self, self.shareID == id else { return }
                    self.shareID = nil
                    guard let image = image else {
                        _ = self.invalid(callback)
                        return
                    }
                    self.presentShare(image, title: title, callback: callback)
                }
            }
            return true
        case "getScreenBrightness":
            callback.onSuccess(["value": QXScreenBrightness.current])
            return true
        case "setScreenBrightness":
            guard let number = params?["value"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue == -1 || (0...1).contains(number.doubleValue) else { return invalid(callback) }
            setBrightness(number.doubleValue < 0 ? nil : CGFloat(number.doubleValue))
        case "vibrate":
            guard let type = params?["type"] as? String, ["short", "long"].contains(type) else { return invalid(callback) }
            // 仅 iPhone 有振动马达。
            guard UIDevice.current.model.hasPrefix("iPhone") else {
                callback.onFail(QXBridgeError.make(.unsupported, message: "设备不支持震动"))
                return true
            }
            if type == "short" {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } else {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        case "chooseContact":
            chooseContact(callback)
            return true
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

    private func canPresent(_ vc: UIViewController) -> Bool {
        vc.viewIfLoaded?.window != nil && vc.presentedViewController == nil && !vc.isBeingDismissed
    }

    private func presentShare(_ item: Any, title: String?, callback: JDBridgeCallBack) {
        guard let vc = presenter, canPresent(vc) else {
            callback.onFail(QXBridgeError.make(.failure, message: "当前无法显示分享面板"))
            return
        }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        sheet.title = title
        if item is UIImage {
            // 宿主没有对应用途说明时，系统的这两个入口会让应用闪退。
            let actions: [(UIActivity.ActivityType, String)] = [
                (.saveToCameraRoll, "NSPhotoLibraryAddUsageDescription"), (.assignToContact, "NSContactsUsageDescription")
            ]
            sheet.excludedActivityTypes = actions.filter { Bundle.main.object(forInfoDictionaryKey: $0.1) == nil }.map { $0.0 }
        }
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = vc.view
            popover.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        vc.present(sheet, animated: true)
        callback.onSuccess(["success": true])
    }

    // 系统选择器在独立进程中运行，应用只拿到用户选中的号码，无需通讯录权限。
    private func chooseContact(_ callback: JDBridgeCallBack) {
        if contactPicker?.presentingViewController == nil { finishContact(nil) }
        guard contactCallback == nil, let vc = presenter, canPresent(vc) else {
            callback.onFail(QXBridgeError.make(.failure, message: "当前无法打开联系人选择"))
            return
        }
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        picker.predicateForSelectionOfContact = NSPredicate(format: "phoneNumbers.@count == 1")
        contactCallback = callback
        contactPicker = picker
        vc.present(picker, animated: true)
    }

    private func finishContact(_ result: [String: Any]?) {
        guard let callback = contactCallback else { return }
        contactCallback = nil
        if let result = result {
            callback.onSuccess(result)
        } else {
            callback.onFail(QXBridgeError.make(.cancelled, message: "已取消选择"))
        }
    }

    private func setBrightness(_ value: CGFloat?) {
        let center = NotificationCenter.default
        if brightness == nil, value != nil {
            appActive = UIApplication.shared.applicationState == .active
            center.addObserver(self, selector: #selector(activeChanged(_:)),
                               name: UIApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(activeChanged(_:)),
                               name: UIApplication.didBecomeActiveNotification, object: nil)
        } else if value == nil {
            center.removeObserver(self)
        }
        brightness = value
        updateBrightness()
    }

    // 进入后台后再改亮度不生效，因此在失去活跃状态时就恢复。
    @objc private func activeChanged(_ notification: Notification) {
        appActive = notification.name == UIApplication.didBecomeActiveNotification
        updateBrightness()
    }

    private func updateBrightness() {
        if let value = brightness, visible, appActive {
            QXScreenBrightness.hold(owner, value: value)
        } else {
            QXScreenBrightness.release(owner)
        }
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
        updateBrightness()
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
        shareID = nil
        setBrightness(nil)
        contactCallback = nil
        if let picker = contactPicker, picker.presentingViewController != nil { picker.dismiss(animated: false) }
        contactPicker = nil
    }

    deinit { resetPage() }
}

extension QXSystemPlugin: CNContactPickerDelegate {
    // 只有一个号码时直接选中联系人，多个号码时由用户在详情里选。
    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        finish(contact, phone: contact.phoneNumbers.first?.value)
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        finish(property.contact, phone: property.value as? CNPhoneNumber)
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        finishContact(nil)
    }

    private func finish(_ contact: CNContact, phone: CNPhoneNumber?) {
        finishContact(["name": CNContactFormatter.string(from: contact, style: .fullName) ?? "",
                       "phone": phone?.stringValue ?? ""])
    }
}
