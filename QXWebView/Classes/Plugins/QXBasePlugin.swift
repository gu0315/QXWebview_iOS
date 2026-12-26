//
//  QXBasePlugin.swift
//  chery_ios
//
//  Created by 顾钱想 on 12/18/25.
//

import UIKit
import AVFoundation
import CoreTelephony
import CoreLocation
@objc(QXBasePlugin)
public class QXBasePlugin: JDBridgeBasePlugin {
    // 统一错误域（极简，仅标识来源）
    private let errorDomain = "QXBasePlugin"
    // 选图 picker 的 delegate 强引用（UIImagePickerController.delegate 为 weak，需保活到回调结束）
    private var imagePickerDelegate: ImagePickerResultDelegate?
    /// 执行JS调用
    @objc public override func excute(_ action: String, params: [AnyHashable : Any], callback: JDBridgeCallBack) -> Bool {
        print("QXBasePlugin-excute-action:\(action)")
        // 页面已关闭，再关一次会把露出来的上一页关掉。与 Android 一致，直接返回成功。
        if callback.closedContainer != nil, ["goBack", "closeWithResult", "closeWebView"].contains(action) {
            callback.onSuccess(["success": true])
            return true
        }
        switch action {
        case "scanQRCode":
            handleScanQRCode(params: params, callback: callback)
            return true
        case "getDeviceInfo":
            handleGetDeviceInfo(callback: callback)
            return true
        case "goBack":
            handleGoBack(callback: callback)
            return true
        case "location":
            handleLocation(params: params, callback: callback)
            return true
        case "downloadAndOpenFile":
            handleDownloadAndOpenFile(params: params, callback: callback)
            return true
        case "openMap":
            handleOpenMap(params: params, callback: callback)
            return true
        case "setNavigationBarStyle":
            handleSetNavigationBarStyle(params: params, callback: callback)
            return true
        case "openWebView":
            handleOpenWebView(params: params, callback: callback)
            return true
        case "closeWithResult":
            handleCloseWithResult(params: params, callback: callback)
            return true
        case "openUrl":
            handleOpenUrl(params: params, callback: callback)
            return true
        case "chooseImage":
            handleChooseImage(params: params, callback: callback)
            return true
        case "setWebCacheToken":
            handleSetWebCacheToken(params: params, callback: callback)
            return true
        case "setStorage":
            handleSetStorage(params: params, callback: callback)
            return true
        case "getStorage":
            handleGetStorage(params: params, callback: callback)
            return true
        case "removeStorage":
            handleRemoveStorage(params: params, callback: callback)
            return true
        case "clearStorage":
            handleClearStorage(callback: callback)
            return true
        case "notifyFirstRender":
            handleNotifyFirstRender(callback: callback)
            return true
        // ---- 以下为新增 action,只新增分支,不改动上面任何已有 action ----
        case "getSDKInfo":
            handleGetSDKInfo(callback: callback)
            return true
        case "getSafeAreaInsets":
            handleGetSafeAreaInsets(callback: callback)
            return true
        case "canOpenUrl":
            handleCanOpenUrl(params: params, callback: callback)
            return true
        case "closeWebView":
            handleCloseWebView(callback: callback)
            return true
        default:
            callback.onFail(NSError(domain: "DeviceInfoPlugin", code: 1001, userInfo: [NSLocalizedDescriptionKey: "未知操作"]))
            return false
        }
    }

    // MARK: - 新增能力(H5 能力探测 / 安全区 / 安装检测 / 关闭容器)

    /// 能力级别:H5 用来判断可用的新能力。1 = getSDKInfo / getSafeAreaInsets / canOpenUrl / closeWebView(三端一致)。
    /// 旧版 SDK 没有 getSDKInfo,调用会失败,H5 据此视为 apiLevel 0。
    // 2 = 网络状态、权限管理、应用前后台、系统交互和独立蓝牙开关监听。
    // 3 = 屏幕亮度、震动、联系人选择、图片分享和容器能力。
    // 4 = 可配置原生导航栏与当前历史项替换。5 = 容器信息和右侧按钮。
    static let apiLevel = 5

    /// 各插件支持的 action(与各插件 excute 的 case 保持同步)
    static let supportedActions: [String: [String]] = [
        "QXNetworkPlugin": ["getNetworkStatus", "subscribeNetworkStatus", "unsubscribeNetworkStatus"],
        "QXPermissionPlugin": ["checkPermission", "requestPermission"],
        "QXAppStatePlugin": ["getAppState", "subscribeAppState", "unsubscribeAppState"],
        "QXSystemPlugin": [
            "setClipboardData", "share", "saveImageToAlbum", "setKeepScreenOn", "getScreenBrightness",
            "setScreenBrightness", "vibrate", "shareImage", "chooseContact",
        ],
        "QXContainerPlugin": [
            "getContainerInfo", "setNavigationBar", "replaceWebView", "canGoBack", "setStatusBarStyle", "hideKeyboard", "subscribeKeyboardHeight", "unsubscribeKeyboardHeight",
        ],
        "QXBluetoothStatePlugin": ["subscribeBluetoothAdapterState", "unsubscribeBluetoothAdapterState"],
        "QXBasePlugin": [
            "scanQRCode", "getDeviceInfo", "goBack", "location", "downloadAndOpenFile", "openMap",
            "setNavigationBarStyle", "openWebView", "closeWithResult", "openUrl", "chooseImage",
            "setWebCacheToken", "setStorage", "getStorage", "removeStorage", "clearStorage", "notifyFirstRender",
            "getSDKInfo", "getSafeAreaInsets", "canOpenUrl", "closeWebView",
        ],
        "QXLifecyclePlugin": ["subscribePageLifecycle", "unsubscribePageLifecycle", "getPageLifecycleState"],
        // openPage 之外的方法透传给宿主 QXWebViewHostDelegate,是否支持由宿主决定
        "QXHostBridgePlugin": ["openPage"],
        "QXBlePlugin": [
            "openBluetoothAdapter", "startBluetoothDevicesDiscovery", "stopBluetoothDevicesDiscovery",
            "createBLEConnection", "getBLEDeviceServices", "getBLEDeviceCharacteristics", "closeBLEConnection",
            "writeBLECharacteristicValue", "notifyBLECharacteristicValueChange", "requestBluetoothPermission",
            "checkBluetoothPermission", "openAppSettings", "closeBluetoothAdapter", "getBluetoothAdapterState",
            "getBluetoothDevices",
        ],
    ]

    /// SDK 信息:{ platform, sdkVersion, apiLevel, actions }
    private func handleGetSDKInfo(callback: JDBridgeCallBack) {
        let version = Bundle(for: QXBasePlugin.self).infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        callback.onSuccess([
            "platform": "ios",
            "sdkVersion": version,
            "apiLevel": QXBasePlugin.apiLevel,
            "actions": QXBasePlugin.supportedActions,
        ])
    }

    /// 安全区(pt,= CSS px):{ top, bottom, left, right, statusBarHeight }
    /// 返回系统 UI(状态栏 / 刘海 / Home 指示条)与 WebView 实际重叠的部分(= WebView 容器的 safeAreaInsets):
    /// 沉浸式下为真实遮挡,非沉浸式(容器已避让)时 top 为 0,H5 不会重复避让。与 Android 含义一致。
    /// 不影响 getDeviceInfo 原有字段。
    private func handleGetSafeAreaInsets(callback: JDBridgeCallBack) {
        DispatchQueue.main.async {
            let webVC = callback.findWebViewController()
            let window = webVC?.view.window
                ?? UIApplication.shared.windows.first(where: { $0.isKeyWindow })
            let insets = webVC?.webView?.safeAreaInsets ?? window?.safeAreaInsets ?? .zero
            let statusBarHeight = window?.windowScene?.statusBarManager?.statusBarFrame.height ?? insets.top
            callback.onSuccess([
                "top": insets.top,
                "bottom": insets.bottom,
                "left": insets.left,
                "right": insets.right,
                "statusBarHeight": statusBarHeight,
            ])
        }
    }

    /// 能否打开某个 URL / scheme:{ canOpen }
    /// 注意:查询第三方 scheme 需宿主在 Info.plist 的 LSApplicationQueriesSchemes 里声明,未声明的一律返回 false
    private func handleCanOpenUrl(params: [AnyHashable: Any], callback: JDBridgeCallBack) {
        guard let urlString = (params["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty,
              let url = URL(string: urlString) else {
            callback.onFail(QXBridgeError.invalidParams("url 不能为空或格式不正确", domain: errorDomain))
            return
        }
        DispatchQueue.main.async {
            callback.onSuccess(["canOpen": UIApplication.shared.canOpenURL(url)])
        }
    }

    /// 关闭当前 WebView 容器(与 Android / 鸿蒙 closeWebView 对齐)。
    /// 不回传结果;打开方若在等结果,走容器原有的返回兜底(与用户点返回一致)。
    private func handleCloseWebView(callback: JDBridgeCallBack) {
        DispatchQueue.main.async {
            guard let webVC = callback.findWebViewController() else {
                callback.onFail(QXBridgeError.notFound("未找到WebViewController", domain: self.errorDomain))
                return
            }
            if let nav = webVC.navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
            } else {
                webVC.dismiss(animated: true, completion: nil)
            }
            callback.onSuccess(["success": true])
        }
    }

    private func handleNotifyFirstRender(callback: JDBridgeCallBack) {
        if let viewController = callback.webViewController as? QXWebViewController {
            viewController.firstRendered()
        } else if let viewController = callback.findWebViewController() {
            viewController.firstRendered()
        }
        callback.onSuccess(["success": true])
    }
    
    // MARK: - 扫码处理（仅保留code+文案）
    private func handleScanQRCode(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        // 检查相机权限
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            startQRScanning(callback: callback)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.startQRScanning(callback: callback)
                    } else {
                        callback.onFail(QXBridgeError.noPermission("没有相机权限", domain: self.errorDomain))
                    }
                }
            }
        case .denied, .restricted:
            callback.onFail(QXBridgeError.noPermission("没有相机权限", domain: errorDomain))
        @unknown default:
            callback.onFail(QXBridgeError.make(.unknown, message: "未知错误", domain: errorDomain))
        }
    }
    
    private func startQRScanning(callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        let scannerVC = QXScannerViewController { [weak self] result in
            guard let self = self else { return }
            if let qrResult = result, !qrResult.isEmpty {
                callback.onSuccess(["data": qrResult, "success": true])
            } else {
                callback.onFail(QXBridgeError.make(.cancelled, message: "扫描结果为空", domain: self.errorDomain))
            }
        }
        guard let topVC = UIApplication.shared.topViewController else {
            callback.onFail(QXBridgeError.notFound("无法获取页面", domain: errorDomain))
            return
        }
        
        let nav = UINavigationController(rootViewController: scannerVC)
        nav.modalPresentationStyle = .fullScreen
        nav.navigationBar.isHidden = true
        topVC.present(nav, animated: true)
    }
    
    /// 获取设备信息
    private func handleGetDeviceInfo(callback: JDBridgeCallBack) {
        let deviceInfo = [
            "deviceModel": Const.appPlatform(),
            "systemVersion": Const.OSVersion(),
            "appVersion": Const.appVersion(),
            "buildVersion": Const.appBuildVersionCode(),
            "screenWidth": Const.screenWidth,
            "screenHeight": Const.screenHeight,
            "isIphoneX": Const.isIphoneX,
            "statusBarHeight": Const.statusBarHeight,
            "navHeight": Const.navBarHeight,
            "navBarHeight": Const.realNavBarHeight,
            "bottomSafeHeight": Const.bottomSafeHeight,
            "locale": Locale.current.identifier,
            "timezone": TimeZone.current.identifier
        ] as [String : Any]
        callback.onSuccess(deviceInfo)
    }
    
    private func handleLocation(params: [AnyHashable : Any]!, callback: JDBridgeCallBack) {
        DispatchQueue.global().async {
            if (!CLLocationManager.locationServicesEnabled()) {
                return
            }
        }
        // 默认值兜底：H5 未传时使用
        var locationParams: [String: Any] = [
            "accuracy": 100,
            "timeout": 3000,
            "requestPermission": true
        ]
        // 透传 H5 传入的参数（支持 accuracy / timeout / wait / requestPermission）
        if let params = params {
            if let accuracy = (params["accuracy"] as? NSNumber)?.intValue {
                locationParams["accuracy"] = accuracy
            }
            if let timeout = (params["timeout"] as? NSNumber)?.intValue {
                locationParams["timeout"] = timeout
            }
            if let wait = (params["wait"] as? NSNumber)?.intValue {
                locationParams["wait"] = wait
            }
            if let requestPermission = params["requestPermission"] as? Bool {
                locationParams["requestPermission"] = requestPermission
            } else if let requestPermission = (params["requestPermission"] as? NSNumber)?.boolValue {
                locationParams["requestPermission"] = requestPermission
            }
        }
        QXLocationManager.manager.paramsData = locationParams
        QXLocationManager.manager.setGetLocationBlock { res in
            callback.onSuccess(res)
        }
        QXLocationManager.manager.startUpdatingLocation()
    }
    

    private func handleGoBack(callback: JDBridgeCallBack) {
        guard let topVC = UIApplication.shared.topViewController else {
            callback.onFail(QXBridgeError.notFound("未找到顶层视图控制器", domain: errorDomain))
            return
        }
        guard let jdWebViewContainer = callback.findJDWebViewContainer(in: topVC.view) else {
            callback.onFail(QXBridgeError.notFound("未找到WebView容器", domain: errorDomain))
            return
        }
        if (jdWebViewContainer.canGoBack()) {
            jdWebViewContainer.goBack()
            callback.onSuccess(["code": 0, "msg": "WebView回退成功"])
        } else {
            if let nav = topVC.navigationController, nav.viewControllers.count > 1 {
                // 导航栈控制器数量>1 → pop返回上一级
                nav.popViewController(animated: true)
                callback.onSuccess([
                    "code": 1,
                    "msg": "WebView无回退历史，执行pop返回上一级",
                    "action": "popViewController"
                ])
            } else {
                // 导航栈只有当前VC → dismiss关闭模态
                topVC.dismiss(animated: true, completion: nil)
                callback.onSuccess([
                    "code": 2,
                    "msg": "WebView无回退历史，执行dismiss关闭页面",
                    "action": "dismissViewController"
                ])
            }
        }
    }
    
    private func handleDownloadAndOpenFile(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        let urlString: String = params["url"] as? String ?? ""
        let isOpen: Bool = params["isOpen"] as? Bool ?? true
        guard let url = URL(string: urlString) else { return }
        let task = URLSession.shared.downloadTask(with: url) { tempLocalURL, response, error in
            if let error = error {
                DispatchQueue.main.async {
                    callback.onSuccess([
                        "code": 500,
                        "msg": "文件下载失败：\(error.localizedDescription)"
                    ])
                }
                return
            }
        
            guard let tempLocalURL = tempLocalURL, let response = response else {
                DispatchQueue.main.async {
                    callback.onSuccess([
                        "code": 400,
                        "msg": "文件下载失败，无文件数据"
                    ])
                }
                return
            }
            
            let originalFileName = (response as? HTTPURLResponse)?.suggestedFilename ?? urlString
            let fallbackFileName = url.lastPathComponent
            let fileName = originalFileName.isEmpty ? fallbackFileName : originalFileName
            
            let documentsDir = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first!
            let permanentFilePath = documentsDir + "/" + fileName
            let permanentFileURL = URL(fileURLWithPath: permanentFilePath)
            do {
                if FileManager.default.fileExists(atPath: permanentFilePath) {
                    try FileManager.default.removeItem(at: permanentFileURL)
                }
                try FileManager.default.copyItem(at: tempLocalURL, to: permanentFileURL)
                DispatchQueue.main.async {
                    if isOpen {
                        let vc = callback.findWebViewController()
                        vc?.openFile(fileURL: permanentFileURL)
                    }
                    
                    callback.onSuccess([
                        "code": 200,
                        "msg": "文件下载成功",
                        "filePath": permanentFilePath
                    ])
                }
                
            } catch {
                // 文件拷贝失败的错误处理
                DispatchQueue.main.async {
                    callback.onSuccess([
                        "code": 500,
                        "msg": "文件保存失败：\(error.localizedDescription)"
                    ])
                }
            }
        }
        task.resume()
    }
    
    private func handleOpenMap(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let params = params else {
            callback.onFail(QXBridgeError.invalidParams("参数不能为空", domain: errorDomain))
            return
        }
        // 使用 String(describing:) 可以确保无论是数字还是字符串都能安全转为 String
        let lat = String(describing: params["latitude"] ?? "")
        let lng = String(describing: params["longitude"] ?? "")
        let name = params["name"] as? String ?? "目的地"
        // 3. 校验关键坐标是否有效
        guard !lat.isEmpty, !lng.isEmpty, lat != "<nil>", lng != "<nil>" else {
            callback.onFail(QXBridgeError.invalidParams("经纬度解析失败", domain: errorDomain))
            return
        }
        guard let topVC = UIApplication.shared.topViewController else {
            callback.onFail(QXBridgeError.notFound("未找到顶层视图控制器", domain: errorDomain))
            return
        }
        // 确保在主线程调用 UI
        DispatchQueue.main.async {
            OpenMapAppUtils.shared.showMapSelectSheet(
                parentVC: topVC,
                lat: lat,
                lng: lng,
                name: name
            )
        }
    }

    private func handleSetNavigationBarStyle(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let style = resolveNavigationBarStyle(from: params) else {
            callback.onFail(QXBridgeError.invalidParams(
                "barStyle 参数无效，支持 default/black 或 0/1",
                domain: errorDomain
            ))
            return
        }
        DispatchQueue.main.async {
            guard let webViewController = callback.findWebViewController() else {
                callback.onFail(QXBridgeError.notFound("未找到WebViewController", domain: self.errorDomain))
                return
            }
            webViewController.setNavigationBarStyleOverride(style)
            callback.onSuccess([
                "code": 0,
                "msg": "navigationBar.barStyle 设置成功",
                "style": self.navigationBarStyleName(for: style),
                "rawValue": self.unifiedNavigationBarRawValue(for: style)
            ])
        }
    }

    private func resolveNavigationBarStyle(from params: [AnyHashable : Any]?) -> UIBarStyle? {
        guard let params = params else { return nil }

        if let styleName = (params["style"] as? String ?? params["barStyle"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() {
            switch styleName {
            case "default", "light":
                return .default
            case "black", "dark":
                return .black
            default:
                break
            }
        }

        if let rawValue = params["style"] as? NSNumber ?? params["barStyle"] as? NSNumber {
            // 统一约定：0=default，1=black（2 兼容 iOS UIBarStyle.black 旧值）
            switch rawValue.intValue {
            case 0:
                return .default
            case 1, 2:
                return .black
            default:
                break
            }
        }

        return nil
    }

    private func navigationBarStyleName(for style: UIBarStyle) -> String {
        switch style {
        case .black:
            return "black"
        default:
            return "default"
        }
    }

    /// 统一对外的数值约定（0=default，1=black），与 Android 对齐
    private func unifiedNavigationBarRawValue(for style: UIBarStyle) -> Int {
        return style == .black ? 1 : 0
    }

    // MARK: - 打开新的 WebView 页面
    /// H5 调用示例:
    /// QXBasePlugin.openWebView({
    ///   url: "https://xxx.com/page",
    ///   query: { id: 1, from: "h5" },   // 可选 会自动拼到 url 的 query 上
    ///   navHidden: true,                  // 可选 是否隐藏导航栏
    ///   immersive: true,                   // 可选 是否沉浸式状态栏
    ///   presentStyle: "push"           // 可选 push / present，默认 push
    ///   forResult: true                      // 可选 需要等待新页面回传时传 true，并用 await 接收
    /// })
    /// 等待回传示例:
    /// const result = await QXBasePlugin.openWebView({ url: "https://xxx/#/pages/b/index", forResult: true })
    /// // result 为新页面通过 closeWithResult 回传的数据；用户直接返回时为 { cancelled: true }
    private func handleOpenWebView(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let params = params,
              let rawUrl = (params["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawUrl.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("url 不能为空", domain: errorDomain))
            return
        }

        let finalUrl = Self.appendQueryParams(to: rawUrl, params: params["query"] as? [String: Any])
        if let raw = params["showReloadButton"] {
            guard let flag = raw as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                callback.onFail(QXBridgeError.invalidParams("showReloadButton 必须为布尔值"))
                return
            }
        }
        let showReloadButton = params["showReloadButton"] as? Bool ?? true
        var navigation: QXNavigationOptions?
        if let raw = params["navigationBar"] {
            guard let fields = raw as? [AnyHashable: Any], let parsed = QXNavigationOptions(fields) else {
                callback.onFail(QXBridgeError.invalidParams("navigationBar 参数无效"))
                return
            }
            navigation = parsed
        }
        let navHidden = (params["navHidden"] as? Bool)
            ?? (params["navHidden"] as? NSNumber)?.boolValue
        let immersive = (params["immersive"] as? Bool)
            ?? (params["immersive"] as? NSNumber)?.boolValue
        let presentStyle = (params["presentStyle"] as? String)?.lowercased() ?? "push"
        // forResult=true 时挂起本次 callback，等待新页面 closeWithResult 或被返回时回传
        let forResult = (params["forResult"] as? Bool)
            ?? (params["forResult"] as? NSNumber)?.boolValue ?? false

        DispatchQueue.main.async {
            guard let topVC = UIApplication.shared.topViewController else {
                callback.onFail(QXBridgeError.notFound("未找到顶层视图控制器", domain: self.errorDomain))
                return
            }
            let webVC = QXWebViewController(url: finalUrl)
            webVC.isRootPage = false
            webVC.showReloadButton = showReloadButton
            if let navHidden = navHidden { webVC.isNavigationBarHidden = navHidden }
            if let immersive = immersive { webVC.isImmersiveStatusBar = immersive }
            if let navigation { webVC.configureNavigation(navigation) }

            if forResult {
                let pageId = UUID().uuidString
                webVC.hostPageId = pageId
                QXPageResultCenter.shared.suspend(pageId, callback: callback)
            }

            if presentStyle == "present" {
                let wrapper = UINavigationController(rootViewController: webVC)
                wrapper.modalPresentationStyle = .fullScreen
                wrapper.navigationBar.isHidden = webVC.isNavigationBarHidden
                topVC.present(wrapper, animated: true)
            } else if let navController = topVC.navigationController {
                navController.pushViewController(webVC, animated: true)
            } else if let navController = topVC as? UINavigationController {
                navController.pushViewController(webVC, animated: true)
            } else {
                // 兜底：没有导航栈时用 present
                let wrapper = UINavigationController(rootViewController: webVC)
                wrapper.modalPresentationStyle = .fullScreen
                wrapper.navigationBar.isHidden = webVC.isNavigationBarHidden
                topVC.present(wrapper, animated: true)
            }

            // forResult 时不立即回调，等待新页面回传
            if !forResult {
                callback.onSuccess([
                    "code": 0,
                    "msg": "打开 WebView 成功",
                    "url": finalUrl
                ])
            }
        }
    }

    // MARK: - 回传数据并关闭当前 WebView
    /// H5 调用示例（在 B 页面）:
    /// await QXBasePlugin.closeWithResult({ data: { vin: "xxx", mac: "yyy" } })
    private func handleCloseWithResult(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        let data: Any = params?["data"] ?? params ?? [:]
        DispatchQueue.main.async {
            guard let webVC = callback.findWebViewController() else {
                callback.onFail(QXBridgeError.notFound("未找到WebViewController", domain: self.errorDomain))
                return
            }
            // 回传给打开方
            if let pageId = webVC.hostPageId {
                QXPageResultCenter.shared.resolve(pageId, data: data)
                webVC.hostPageId = nil // 标记已消费，避免返回兜底重复回传
            }
            // 关闭当前页：优先 pop，无导航栈则 dismiss
            if let nav = webVC.navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
            } else {
                webVC.dismiss(animated: true, completion: nil)
            }
            callback.onSuccess(["success": true]) // 给 B 本次调用的 ack
        }
    }

    // MARK: - 打开 URL（系统设置、定位、蓝牙、电话、邮件、第三方 App 等）
    /// H5 调用示例:
    /// QXBasePlugin.openUrl({ type: "settings" })                  // 打开本 App 的设置页
    /// QXBasePlugin.openUrl({ type: "location" })                  // 尝试打开定位设置
    /// QXBasePlugin.openUrl({ type: "notification" })              // 通知设置
    /// QXBasePlugin.openUrl({ type: "bluetooth" })                 // 蓝牙
    /// QXBasePlugin.openUrl({ type: "wifi" })                      // 无线局域网
    /// QXBasePlugin.openUrl({ url: "tel:10086" })                  // 拨号
    /// QXBasePlugin.openUrl({ url: "mailto:a@b.com" })             // 发邮件
    /// QXBasePlugin.openUrl({ url: "https://xxx.com", query: {a:1} }) // 任意 URL + 拼参数
    private func handleOpenUrl(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        let typeString = (params?["type"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let inputUrl = (params?["url"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let queryParams = (params?["query"] as? [String: Any])
            ?? (params?["params"] as? [String: Any])

        let resolvedUrl = resolveSystemUrl(for: typeString, fallback: inputUrl)
        guard !resolvedUrl.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("url 或 type 不能同时为空", domain: errorDomain))
            return
        }
        let finalUrl = Self.appendQueryParams(to: resolvedUrl, params: queryParams)
        guard let url = URL(string: finalUrl) else {
            callback.onFail(QXBridgeError.invalidParams("url 格式错误: \(finalUrl)", domain: errorDomain))
            return
        }
        DispatchQueue.main.async {
            guard UIApplication.shared.canOpenURL(url) else {
                callback.onFail(QXBridgeError.make(
                    .unsupported,
                    message: "当前设备无法打开此 URL",
                    domain: self.errorDomain,
                    data: ["url": finalUrl]
                ))
                return
            }
            UIApplication.shared.open(url, options: [:]) { success in
                if success {
                    callback.onSuccess([
                        "code": 0,
                        "msg": "打开成功",
                        "url": finalUrl
                    ])
                } else {
                    callback.onFail(QXBridgeError.failure(
                        "打开失败",
                        domain: self.errorDomain,
                        data: ["url": finalUrl]
                    ))
                }
            }
        }
    }

    /// 根据 type 解析系统页面 URL（未匹配则返回 fallback）
    private func resolveSystemUrl(for type: String, fallback: String) -> String {
        switch type {
        case "", "url", "custom":
            return fallback
        case "notification", "notifications", "notification-settings":
            if #available(iOS 16.0, *) {
                return UIApplication.openNotificationSettingsURLString
            }
            return UIApplication.openSettingsURLString
        case "settings", "app-settings", "appsettings",
             "camera", "camera-settings",
             "photo", "photos", "gallery",
             "location", "location-settings",
             "bluetooth", "ble",
             "wifi", "wlan",
             "cellular", "mobile-data",
             "general", "privacy":
            return UIApplication.openSettingsURLString

        default:
            return fallback
        }
    }

    // MARK: - 设置 Web 缓存 token（H5 控制清缓存）
    /// H5 调用示例（建议放在 App 入口 onLaunch / 首屏初始化处）:
    /// QXBasePlugin.setWebCacheToken({ token: "2026-06-08" })
    /// // token 变化时 App 清一次 HTTP 缓存（保留登录态）；token 不变则跳过、零开销。
    /// // 需要让所有设备强制清一次缓存时（如线上缓存异常），H5 部署时改这个 token 即可，无需 App 发版。
    /// // 返回: { code, msg, cleared, token } —— cleared 表示本次是否真的清了缓存。
    private func handleSetWebCacheToken(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        let token = (params?["token"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("token 不能为空", domain: errorDomain))
            return
        }
        QXWebViewController.purgeHTTPCacheIfTokenChanged(token) { cleared in
            callback.onSuccess([
                "code": 0,
                "msg": cleared ? "缓存已清理" : "token 未变化，已跳过",
                "cleared": cleared,
                "token": token
            ])
        }
    }

    // MARK: - 原生 KV 存储(替代易丢失的 localStorage)
    /// 存储命名空间:与其他模块的 UserDefaults 隔离,避免 key 冲突。
    private static let storageSuiteName = "com.qx.bridge.storage"
    private static let storageDefaults: UserDefaults = {
        UserDefaults(suiteName: storageSuiteName) ?? .standard
    }()

    /// H5 调用:QXBasePlugin.setStorage({ key: "token", value: "xxx" })
    /// - value 支持 String / Number / Bool / Array / Dictionary,JSON 可序列化。
    private func handleSetStorage(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let key = (params?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("key 不能为空", domain: errorDomain))
            return
        }
        let value = params?["value"]
        if value == nil || value is NSNull {
            Self.storageDefaults.removeObject(forKey: key)
        } else {
            Self.storageDefaults.set(value, forKey: key)
        }
        callback.onSuccess(["code": 0, "msg": "ok", "key": key])
    }

    /// H5 调用:const res = await QXBasePlugin.getStorage({ key: "token" })
    /// - 返回:{ code, value }。key 不存在时 value 为 null。
    private func handleGetStorage(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let key = (params?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("key 不能为空", domain: errorDomain))
            return
        }
        let value = Self.storageDefaults.object(forKey: key) ?? NSNull()
        callback.onSuccess(["code": 0, "key": key, "value": value])
    }

    /// H5 调用:QXBasePlugin.removeStorage({ key: "token" })
    private func handleRemoveStorage(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        guard let key = (params?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            callback.onFail(QXBridgeError.invalidParams("key 不能为空", domain: errorDomain))
            return
        }
        Self.storageDefaults.removeObject(forKey: key)
        callback.onSuccess(["code": 0, "msg": "ok", "key": key])
    }

    /// H5 调用:QXBasePlugin.clearStorage()
    /// 清空 Bridge 自有命名空间,**不影响 App 其它 UserDefaults**。
    private func handleClearStorage(callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        Self.storageDefaults.removePersistentDomain(forName: Self.storageSuiteName)
        callback.onSuccess(["code": 0, "msg": "ok"])
    }

    /// 将字典参数拼到已有 URL 的 query 上（保留原 query，自动做百分号编码）
    private static func appendQueryParams(to urlString: String, params: [String: Any]?) -> String {
        guard let params = params, !params.isEmpty else { return urlString }
        guard var components = URLComponents(string: urlString) else { return urlString }
        var items = components.queryItems ?? []
        for (key, value) in params {
            items.append(URLQueryItem(name: key, value: String(describing: value)))
        }
        components.queryItems = items
        return components.url?.absoluteString ?? urlString
    }
}

// MARK: - 选择图片（相册 / 拍照）
extension QXBasePlugin {
    /// H5 调用示例:
    /// const res = await QXBasePlugin.chooseImage({ sourceType: ["album","camera"], maxSize: 1280 })
    /// // res = { count, images: [{ base64, path, width, height, size }] }
    /// // base64 形如 "data:image/jpeg;base64,..."；path 为本地 file:// 路径
    /// // 用户取消时走 error 回调（code = cancelled）
    fileprivate func handleChooseImage(params: [AnyHashable : Any]!, callback: JDBridgeCallBack!) {
        guard let callback = callback else { return }
        let sources = ((params?["sourceType"] as? [String])?.map { $0.lowercased() }) ?? ["album", "camera"]
        let allowAlbum = sources.contains("album")
        let allowCamera = sources.contains("camera")
        let maxSize = (params?["maxSize"] as? NSNumber)?.intValue ?? 1280
        let quality = (params?["quality"] as? NSNumber)?.doubleValue ?? 0.8

        DispatchQueue.main.async {
            guard let topVC = UIApplication.shared.topViewController else {
                callback.onFail(QXBridgeError.notFound("未找到顶层视图控制器", domain: self.errorDomain))
                return
            }

            let present: (UIImagePickerController.SourceType) -> Void = { [weak self] source in
                guard let self = self else { return }
                guard UIImagePickerController.isSourceTypeAvailable(source) else {
                    callback.onFail(QXBridgeError.make(.unsupported, message: "设备不支持该来源", domain: self.errorDomain))
                    return
                }
                let picker = UIImagePickerController()
                picker.sourceType = source
                picker.allowsEditing = true // 头像场景便于裁剪
                let delegate = ImagePickerResultDelegate(callback: callback, maxSize: maxSize, quality: quality) { [weak self] in
                    self?.imagePickerDelegate = nil
                }
                self.imagePickerDelegate = delegate
                picker.delegate = delegate
                topVC.present(picker, animated: true)
            }

            if allowAlbum && allowCamera {
                let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
                sheet.addAction(UIAlertAction(title: "拍照", style: .default) { _ in present(.camera) })
                sheet.addAction(UIAlertAction(title: "从相册选择", style: .default) { _ in present(.photoLibrary) })
                sheet.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                    callback.onFail(QXBridgeError.make(.cancelled, message: "用户取消", domain: self.errorDomain))
                })
                if let pop = sheet.popoverPresentationController {
                    pop.sourceView = topVC.view
                    pop.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.maxY - 1, width: 1, height: 1)
                    pop.permittedArrowDirections = []
                }
                topVC.present(sheet, animated: true)
            } else if allowCamera {
                present(.camera)
            } else {
                present(.photoLibrary)
            }
        }
    }
}

// MARK: - 选图结果处理（压缩 + base64 + 本地路径）
final class ImagePickerResultDelegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let callback: JDBridgeCallBack
    private let maxSize: Int
    private let quality: Double
    private let onFinish: () -> Void
    private let errorDomain = "QXBasePlugin"

    init(callback: JDBridgeCallBack, maxSize: Int, quality: Double, onFinish: @escaping () -> Void) {
        self.callback = callback
        self.maxSize = maxSize
        self.quality = quality
        self.onFinish = onFinish
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
        let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true)
        defer { onFinish() }

        guard let original = image else {
            callback.onFail(QXBridgeError.make(.failure, message: "未获取到图片", domain: errorDomain))
            return
        }
        let resized = Self.resize(original, maxSize: maxSize)
        guard let data = resized.jpegData(compressionQuality: CGFloat(quality)) else {
            callback.onFail(QXBridgeError.make(.failure, message: "图片压缩失败", domain: errorDomain))
            return
        }
        let base64 = "data:image/jpeg;base64," + data.base64EncodedString()
        var path = ""
        let fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("img_\(UUID().uuidString).jpg")
        if (try? data.write(to: fileURL)) != nil {
            path = fileURL.absoluteString // file://...
        }
        let item: [String: Any] = [
            "base64": base64,
            "path": path,
            "width": Int(resized.size.width),
            "height": Int(resized.size.height),
            "size": data.count
        ]
        callback.onSuccess(["count": 1, "images": [item]])
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        callback.onFail(QXBridgeError.make(.cancelled, message: "用户取消", domain: errorDomain))
        onFinish()
    }

    /// 等比缩放到最长边不超过 maxSize
    static func resize(_ image: UIImage, maxSize: Int) -> UIImage {
        let maxDim = CGFloat(maxSize)
        let w = image.size.width, h = image.size.height
        let longSide = max(w, h)
        guard maxDim > 0, longSide > maxDim else { return image }
        let scale = maxDim / longSide
        let newSize = CGSize(width: floor(w * scale), height: floor(h * scale))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

// MARK: - 跨 WebView 回传：挂起回调中心（SDK 内部）
/// openWebViewForResult 打开新页面时把 callback 挂起，B 调 closeWithResult（或被返回）时回传。
/// 用字典以 pageId 索引，支持 A→B→C 多层嵌套互不串扰。所有访问都在主线程。
final class QXPageResultCenter {
    static let shared = QXPageResultCenter()
    private init() {}

    private var callbacks: [String: JDBridgeCallBack] = [:]

    func suspend(_ id: String, callback: JDBridgeCallBack) {
        callbacks[id] = callback
    }

    /// B 主动回传
    func resolve(_ id: String, data: Any) {
        guard let callback = callbacks.removeValue(forKey: id) else { return }
        callback.onSuccess(data)
    }

    /// 被返回（未回传）的取消兜底
    func cancel(_ id: String) {
        guard let callback = callbacks.removeValue(forKey: id) else { return }
        callback.onSuccess(["cancelled": true])
    }
}

extension UIViewController {
    func topMostViewController() -> UIViewController? {
        if let presented = presentedViewController {
            return presented.topMostViewController()
        }
        if let tabBar = self as? UITabBarController {
            return tabBar.selectedViewController?.topMostViewController() ?? self
        }
        if let nav = self as? UINavigationController {
            return nav.visibleViewController?.topMostViewController() ?? self
        }
        return self
    }
}

extension UIApplication {
    var topViewController: UIViewController? {
        let window = connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?
            .windows
            .first(where: { $0.isKeyWindow })
        return window?.rootViewController?.topMostViewController()
    }
}

extension UIView {
    var viewController: UIViewController? {
        var responder: UIResponder? = self
        while responder != nil {
            if let vc = responder as? UIViewController {
                return vc
            }
            responder = responder?.next
        }
        return nil
    }
}
