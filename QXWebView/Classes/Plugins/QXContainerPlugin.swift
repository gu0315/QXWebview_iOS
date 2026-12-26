import UIKit
import ImageIO

/// 校验 http(s) 绝对地址。
/// 只解析协议和主机部分：路径里的 { | 等字符在 iOS 16 及更早的系统会让整个地址解析失败。
private func isHttpURL(_ raw: String) -> Bool {
    guard !raw.contains("\\"), raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
          let origin = raw.range(of: "^[A-Za-z]+://[^/?#]+", options: .regularExpression),
          let url = URLComponents(string: String(raw[origin])), let scheme = url.scheme?.lowercased(),
          ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil, (0...65535).contains(url.port ?? 0) else { return false }
    return true
}

/// 用 JSON 编码安全传给网页。
private func replacementLiteral(_ raw: String) -> String? {
    guard isHttpURL(raw), let data = try? JSONEncoder().encode(raw) else { return nil }
    return String(data: data, encoding: .utf8)
}

/// 下载远程返回图标。失败时页面继续显示默认箭头。
enum QXNavigationIcon {
    private static let maxBytes = 512 * 1024
    private static let maxSide = 1024
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        return cache
    }()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["Accept": "image/png,image/jpeg"]
        return URLSession(configuration: config)
    }()

    static func cached(_ raw: String) -> UIImage? { cache.object(forKey: raw as NSString) }

    /// completion 在主线程调用，失败时为 nil。
    static func load(_ raw: String, completion: @escaping (UIImage?) -> Void) {
        // iOS 16 及更早的系统不会自动编码中文等字符。
        let allowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "#%[]"))
        guard let url = URL(string: raw) ?? raw.addingPercentEncoding(withAllowedCharacters: allowed).flatMap({ URL(string: $0) }) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        session.downloadTask(with: url) { file, response, _ in
            var icon: UIImage?
            if let file, (response as? HTTPURLResponse)?.statusCode == 200,
               let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
               let data = try? Data(contentsOf: file) {
                icon = decode(data)
            }
            if let icon { cache.setObject(icon, forKey: raw as NSString) }
            DispatchQueue.main.async { completion(icon) }
        }.resume()
    }

    private static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, (1...maxSide).contains(w),
              let h = properties[kCGImagePropertyPixelHeight] as? Int, (1...maxSide).contains(h),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), 128)
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 仅在显式传入 navigationBar 或调用 setNavigationBar 时启用。
struct QXNavigationOptions {
    var rightButtons: [QXRightButton] = []
    var visible = true
    var title = ""
    var titleColor = "#191919"
    var backgroundColor = "#FFFFFF"
    var statusBarColor = "follow"
    var statusBarStyle = "auto"
    var backIconSize: CGFloat = 20
    var backTextSize: CGFloat = 16
    var backText = ""
    var backColor = "#191919"
    var backIcon = "arrow"
    var backVisible = true
    var backAction = "back"
    var image: UIImage?

    init() {}
    init?(_ fields: [AnyHashable: Any], over current: QXNavigationOptions? = nil) {
        self = current ?? QXNavigationOptions()
        guard !fields.isEmpty else { return nil }
        for (key, raw) in fields {
            guard let field = key as? String else { return nil }
            if field == "rightButtons" {
                guard let list = raw as? [[String: Any]], list.count <= 2 else { return nil }
                let actions = list.compactMap(QXRightButton.init)
                guard actions.count == list.count, Set(actions.map { $0.id }).count == list.count else { return nil }
                rightButtons = actions
                continue
            }
            if field == "visible" || field == "backVisible" {
                guard let flag = raw as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return nil }
                if field == "visible" { visible = flag.boolValue } else { backVisible = flag.boolValue }
                continue
            }
            if field == "backIconSize" || field == "backTextSize" {
                guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.rounded() == number.doubleValue,
                      (12.0...(field == "backIconSize" ? 32.0 : 20.0)).contains(number.doubleValue) else { return nil }
                let size = CGFloat(number.doubleValue)
                if field == "backIconSize" { backIconSize = size } else { backTextSize = size }
                continue
            }
            guard let text = raw as? String else { return nil }
            switch field {
            case "title" where text.utf16.count <= 128: title = text
            case "backText" where text.utf16.count <= 16: backText = text
            case "backAction" where ["back", "close", "custom"].contains(text): backAction = text
            case "backIcon":
                if ["arrow", "close", "none"].contains(text) {
                    image = nil
                } else if text.utf16.count <= 2048, isHttpURL(text) {
                    if text != backIcon { image = QXNavigationIcon.cached(text) }
                } else {
                    guard let icon = Self.decodeIcon(text) else { return nil }
                    image = icon
                }
                backIcon = text
            case "statusBarStyle" where ["auto", "light", "dark"].contains(text): statusBarStyle = text
            case "statusBarColor" where text == "follow": statusBarColor = text
            case "backgroundColor", "titleColor", "backColor", "statusBarColor":
                guard text.utf16.count == 7, text.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return nil }
                if field == "titleColor" { titleColor = text }
                else if field == "backColor" { backColor = text }
                else if field == "statusBarColor" { statusBarColor = text }
                else { backgroundColor = text }
            default: return nil
            }
        }
        if backVisible && backIcon == "none" && backText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
    }

    /// 还没下载好的远程图标地址。此时先显示默认箭头。
    var pendingIcon: String? {
        image == nil && !["arrow", "close", "none"].contains(backIcon) ? backIcon : nil
    }

    private static func decodeIcon(_ text: String) -> UIImage? {
        let prefix = "data:image/png;base64,"
        guard text.hasPrefix(prefix), text.utf16.count <= prefix.count + 21848,
              let data = Data(base64Encoded: String(text.dropFirst(prefix.count))), data.count <= 16384,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, (1...128).contains(w),
              let h = properties[kCGImagePropertyPixelHeight] as? Int, (1...128).contains(h),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return UIImage(cgImage: cg)
    }

    var resolvedStatusColor: String { statusBarColor == "follow" ? backgroundColor : statusBarColor }

    var resolvedStatusStyle: UIStatusBarStyle {
        if statusBarStyle != "auto" { return statusBarStyle == "dark" ? .darkContent : .lightContent }
        let rgb = UInt32(resolvedStatusColor.dropFirst(), radix: 16) ?? 0
        func linear(_ byte: UInt32) -> Double {
            let c = Double(byte & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        return luminance > 0.17912878475 ? .darkContent : .lightContent
    }

    func buttonImage() -> UIImage? {
        if let cg = image?.cgImage {
            let scale = CGFloat(max(cg.width, cg.height)) / backIconSize
            return UIImage(cgImage: cg, scale: scale, orientation: .up).withRenderingMode(.alwaysOriginal)
        }
        guard backIcon != "none" else { return nil }
        // 与 Android、鸿蒙共用 24 × 24 的路径坐标，图标不随文字字号缩放。
        let size = CGSize(width: backIconSize, height: backIconSize)
        return UIGraphicsImageRenderer(size: size).image { context in
            let c = context.cgContext
            c.scaleBy(x: backIconSize / 24, y: backIconSize / 24)
            c.setLineWidth(2.4)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            if backIcon == "close" {
                c.move(to: CGPoint(x: 5, y: 5))
                c.addLine(to: CGPoint(x: 19, y: 19))
                c.move(to: CGPoint(x: 19, y: 5))
                c.addLine(to: CGPoint(x: 5, y: 19))
            } else {
                c.move(to: CGPoint(x: 16, y: 3.5))
                c.addLine(to: CGPoint(x: 7.5, y: 12))
                c.addLine(to: CGPoint(x: 16, y: 20.5))
            }
            c.strokePath()
        }.withRenderingMode(.alwaysTemplate)
    }

    static func color(_ hex: String) -> UIColor {
        let n = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                       blue: CGFloat(n & 255) / 255, alpha: 1)
    }
}

/// 容器能力：返回历史、状态栏文字颜色和键盘。
final class QXContainerPlugin: JDBridgeBasePlugin {
    weak var controller: QXWebViewController?
    private var last: Int?

    override func excute(_ action: String, params: [AnyHashable: Any]?, callback: JDBridgeCallBack) -> Bool {
        switch action {
        case "replaceWebView":
            guard let url = params?["url"] as? String, let literal = replacementLiteral(url) else {
                callback.onFail(QXBridgeError.invalidParams("url 无效"))
                return true
            }
            guard let page = controller?.webView?.realWebView else {
                callback.onFail(QXBridgeError.notFound())
                return true
            }
            callback.onSuccess(["success": true])
            page.evaluateJavaScript("window.location.replace(\(literal))")
        case "setNavigationBar":
            guard let controller, controller.navigationController?.viewControllers.contains(controller) == true else {
                callback.onFail(QXBridgeError.make(.unsupported, message: "当前页面没有导航控制器"))
                return true
            }
            guard let fields = params, let options = QXNavigationOptions(fields, over: controller.navigationOptions) else {
                callback.onFail(QXBridgeError.invalidParams("导航栏参数无效"))
                return true
            }
            controller.configureNavigation(options)
            callback.onSuccess(["success": true])
        case "getContainerInfo":
            if let controller { callback.onSuccess(controller.containerInfo()) }
            else { callback.onFail(QXBridgeError.make(.unsupported, message: "容器不可用")) }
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

struct QXRightButton {
    let id: String
    let icon: String
    let style: QXNavigationOptions
    var enabled = true
    var loading = false
    var badge = ""

    init?(_ raw: [String: Any]) {
        guard let id = raw["id"] as? String, (1...32).contains(id.utf16.count),
              id.range(of: "[^A-Za-z0-9_-]", options: .regularExpression) == nil else { return nil }
        self.id = id
        icon = raw["icon"] as? String ?? ""
        var fields: [AnyHashable: Any] = ["backVisible": false]
        for (key, value) in raw {
            switch key {
            case "id": break
            case "text": fields["backText"] = value
            case "color": fields["backColor"] = value
            case "textSize": fields["backTextSize"] = value
            case "iconSize": fields["backIconSize"] = value
            case "visible": fields["visible"] = value
            case "enabled", "loading":
                guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return nil }
                if key == "enabled" { enabled = flag.boolValue } else { loading = flag.boolValue }
            case "badge":
                guard let str = value as? String, str.range(of: #"^(dot|[0-9]{1,2}[+]?)\z"#,
                      options: .regularExpression) != nil else { return nil }
                badge = str
            case "icon":
                guard !icon.isEmpty, !["arrow", "close", "none"].contains(icon) else { return nil }
                if !["help", "more", "refresh"].contains(icon) { fields["backIcon"] = value }
            default: return nil
            }
        }
        guard let style = QXNavigationOptions(fields),
              !icon.isEmpty || !style.backText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.style = style
    }
}
