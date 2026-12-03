//
//  QXWebViewHostDelegate.swift
//  QXWebView
//
//  SDK 对外暴露的协议，宿主 APP 需要实现此协议来处理 SDK 的回调
//

import UIKit

/// SDK 回调宿主 APP 的协议
@objc public protocol QXWebViewHostDelegate: AnyObject {
    
    /// SDK 请求打开宿主 APP 的页面
    /// - Parameters:
    ///   - url: 页面名称/路由
    ///   - params: 参数
    ///   - completion: 执行结果回调
    @objc optional func webViewRequestOpenPage(url: String, 
                                               params: [String: Any]?, 
                                               completion: @escaping (Any?) -> Void)

    /// SDK 请求打开宿主 APP 的页面（增强版，携带来源 WebViewController）
    /// 仅作为增量能力开放，未实现时会自动回退到旧方法。
    @objc optional func webViewRequestOpenPage(webViewController: QXWebViewController,
                                               url: String,
                                               params: [String: Any]?,
                                               completion: @escaping (Any?) -> Void)
    
    /// SDK 请求调用宿主 APP 的自定义方法
    /// - Parameters:
    ///   - methodName: 方法名
    ///   - params: 参数
    ///   - completion: 执行结果回调
    @objc optional func webViewRequestCustomMethod(methodName: String, 
                                                   params: [String: Any]?, 
                                                   completion: @escaping (Any?) -> Void)

    /// SDK 请求调用宿主 APP 的自定义方法（增强版，携带来源 WebViewController）
    /// 仅作为增量能力开放，未实现时会自动回退到旧方法。
    @objc optional func webViewRequestCustomMethod(webViewController: QXWebViewController,
                                                   methodName: String,
                                                   params: [String: Any]?,
                                                   completion: @escaping (Any?) -> Void)

    /// SDK 请求调用宿主 APP 的自定义方法（支持回传中间状态，如 进行中 → 已完成）
    /// 仅作为增量能力开放：H5 调用时传了 progress 才优先走此方法；没传 progress 或未实现此方法时走上面两个旧方法，行为不变。
    /// - Parameters:
    ///   - progress: 回传中间状态，可调用多次，H5 的 progress 回调收到；completion 之后再调会被忽略
    ///   - completion: 最终结果，只认第一次调用，调用后本次调用结束
    /// progress / completion 均可在任意线程调用，SDK 内部切主线程执行 JS。
    /// 不需要中间状态的方法直接调 completion 即可。
    @objc optional func webViewRequestCustomMethod(webViewController: QXWebViewController,
                                                   methodName: String,
                                                   params: [String: Any]?,
                                                   progress: @escaping (Any?) -> Void,
                                                   completion: @escaping (Any?) -> Void)
}
