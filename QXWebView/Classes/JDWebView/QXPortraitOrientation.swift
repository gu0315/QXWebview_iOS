//
//  QXPortraitOrientation.swift
//  QXWebView
//
//  SDK 的全屏页面(H5 容器、扫码)只允许竖屏,宿主其他页面的方向不受影响。
//

import UIKit
import ObjectiveC

/// 只允许竖屏的 SDK 页面。
protocol QXPortraitPage: AnyObject {}

enum QXPortraitOrientation {

    /// 宿主 App 是否支持竖屏(读 Info.plist)。只支持横屏的 App 若强制竖屏,
    /// 系统找不到共同方向会抛 UIApplicationInvalidInterfaceOrientation 闪退,此时保持原行为。
    static let appSupportsPortrait: Bool = {
        let info = Bundle.main.infoDictionary ?? [:]
        let padKey = "UISupportedInterfaceOrientations~ipad"
        let key = UIDevice.current.userInterfaceIdiom == .pad && info[padKey] != nil
            ? padKey : "UISupportedInterfaceOrientations"
        // 未声明时系统默认支持竖屏。
        guard let list = info[key] as? [String] else { return true }
        return list.contains("UIInterfaceOrientationPortrait")
    }()

    /// UINavigationController / UITabBarController 默认不询问子页面支持的方向,
    /// 被 push 进宿主导航栈的 H5 页面单靠自身声明无法生效。这里在栈顶是 SDK 页面时
    /// 改由该页面决定,其余情况仍走原实现,宿主无需改 AppDelegate 或导航控制器。
    static func install() {
        _ = installed
    }

    private static let installed: Void = {
        let selector = #selector(getter: UIViewController.supportedInterfaceOrientations)
        swizzle(UINavigationController.self, selector,
                #selector(UINavigationController.qx_supportedInterfaceOrientations))
        swizzle(UITabBarController.self, selector,
                #selector(UITabBarController.qx_supportedInterfaceOrientations))
    }()

    /// 沿导航栈 / 选中的 tab 找到当前显示的 SDK 页面。
    static func portraitPage(in viewController: UIViewController?) -> UIViewController? {
        switch viewController {
        case let page as UIViewController & QXPortraitPage:
            return page
        case let nav as UINavigationController:
            return portraitPage(in: nav.topViewController)
        case let tab as UITabBarController:
            return portraitPage(in: tab.selectedViewController)
        default:
            return nil
        }
    }

    /// 页面进出后让系统重新查询方向:进入 H5 时转回竖屏,离开后恢复宿主页面的方向。
    static func refresh(_ viewController: UIViewController?, enteringPortrait: Bool) {
        guard let viewController = viewController else { return }
        if #available(iOS 16.0, *) {
            viewController.setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            // iOS 16 以前 push 竖屏页不会主动旋转,需先把设备方向设为竖屏。
            if enteringPortrait, appSupportsPortrait,
               UIApplication.shared.qx_interfaceOrientation?.isLandscape == true {
                UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    private static func swizzle(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let replacementMethod = class_getInstanceMethod(cls, replacement) else { return }
        // 该类没有自己实现原方法时先补一个,避免改到 UIViewController 的实现。
        if class_addMethod(cls, original, method_getImplementation(replacementMethod),
                           method_getTypeEncoding(replacementMethod)) {
            class_replaceMethod(cls, replacement, method_getImplementation(originalMethod),
                                method_getTypeEncoding(originalMethod))
        } else {
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }
}

extension UINavigationController {
    @objc dynamic func qx_supportedInterfaceOrientations() -> UIInterfaceOrientationMask {
        if let page = QXPortraitOrientation.portraitPage(in: topViewController) {
            return page.supportedInterfaceOrientations
        }
        // 交换后这里调用的是原实现。
        return qx_supportedInterfaceOrientations()
    }
}

extension UITabBarController {
    @objc dynamic func qx_supportedInterfaceOrientations() -> UIInterfaceOrientationMask {
        if let page = QXPortraitOrientation.portraitPage(in: selectedViewController) {
            return page.supportedInterfaceOrientations
        }
        // 交换后这里调用的是原实现。
        return qx_supportedInterfaceOrientations()
    }
}

private extension UIApplication {
    var qx_interfaceOrientation: UIInterfaceOrientation? {
        connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first
    }
}
