//
//  JDBridgeManager.h
/*
 MIT License

Copyright (c) 2022 JD.com, Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
 */


#import <Foundation/Foundation.h>
#import "JDBridgeBasePlugin.h"
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

/// An Object to manager jsbridge
@interface JDBridgeManager : NSObject

//you may have the same bridge with WKScriptMessageHandler. just turn your bridge instance here.
@property(nonatomic, weak)id<WKScriptMessageHandler>       jdBridgeDelegate;

#pragma mark - 全局配置(新增,默认值 = 原有行为,已接入宿主不设置则无任何变化)

/// 可信域名。默认空数组 = 不限制(原有行为)。
/// 非空时:发起调用的页面(frame)host 不在列表内的桥接调用会被拒绝(错误码 1006),
/// 支持子域名(配 "cheryge.com" 可匹配 "a.cheryge.com",也可写 "*.cheryge.com"),本地 file:// 页面始终放行;
/// 内部 _jdbridge 通道(桥初始化、JS 回包)不受影响。建议在创建任何 WebView 之前设置。
@property (class, nonatomic, copy) NSArray<NSString *> *qx_trustedHosts;

/// 是否拒绝 iframe(非主框架)发起的桥接调用。默认 NO(原有行为)。
@property (class, nonatomic, assign) BOOL qx_blockSubFrameCalls;

/// 是否打印桥接调用日志([QXBridge] 插件.方法 / 来源 host / 拒绝原因)。默认 NO(原有行为)。
@property (class, nonatomic, assign) BOOL qx_logEnabled;

/// return a  manager
/// @param webView  wkwebview instance only, or will return nil.
/// important : JDBridgeManager ----> weak ----> webView, so you must make it strong in other instance
+ (nullable JDBridgeManager *)bridgeForWebView:(WKWebView *)webView;

/// to add your custom message handlers, you may add serval handlers for diffent functions.
/// eg.
///  messageHandler is@[@"XWebView"] .
/// window.webkit.messageHandlers.XWebView.postMessage(obj) can invoke
/// we had remove messagehandlers while JDBridgeManager dealloc
/// @param messageHanders  messageHandlers
- (void)addScriptMessageHandlers:(NSArray<NSString *> *)messageHanders;

/// remove all messageHandlers, it is not required!
- (void)unregisterScriptMessageHandler;

/// add userscript
/// @param userScript userscript
/// @param injectTime injecttime
/// @param forMainFrameOnly position
- (void)addUserScript:(NSString *)userScript
           injectTime:(WKUserScriptInjectionTime)injectTime
     forMainFrameOnly:(BOOL)forMainFrameOnly;

@end


@interface JDBridgeManager (JSAPI)

/// for jsbridge: if page is changed, we reset some state
- (void)resetJsContext;

/// 只发送给已经主动订阅的当前网页，不加入下一网页的启动队列。
- (void)sendPageEventForPlugin:(NSString *)pluginName
                        params:(NSDictionary *)params NS_SWIFT_NAME(sendPageEvent(plugin:params:));

/// register default jsPlugin
/// @param defaultPlugin default jsPlugin
- (void)registerDefaultPlugin:(JDBridgeBasePlugin *)defaultPlugin;

/// 注册指定名称插件
- (void)registerPluginWithName:(NSString *)pluginName
                plugin:(JDBridgeBasePlugin *)plugin;
/// 卸载插件
- (void)unregisterPluginWithName:(NSString *)pluginName;


/// call default js plugin which named with prooperty defaultJsPluginName
/// @param message message, eg: built_in NSDictionary、NSArray、NSString、 NSNumber
/// @param callback callback from js.
- (void)callDefaultPluginWithParams:(id)message
                             callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback;

///Call js plugin with callback
/// @param message message, it must be NSString, NSArray, NSNumber, NSDictionary
/// @param pluginName jsplugin name
/// @param callback callback from webview.
- (void)callJSWithPluginName:(nullable NSString *)pluginName
                      params:(nullable id)message
                    callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback;

/// call js plugin with progress and callback
/// @param pluginName plugin name
/// @param message message, it must be NSString, NSArray, NSNumber, NSDictionary
/// @param progress progress callback
/// @param callback final callback
- (void)callJSWithPluginName:(nullable NSString *)pluginName
                      params:(nullable id)message
                    progress:(nullable void(^)(id _Nullable obj))progress
                    callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback;

@end


@interface JDBridgeManager (Event)

/// App or webview event to h5
/// @param eventName eventName
- (void)dispatchEvent:(NSString *)eventName;

/// App or webview event to h5 with params
/// @param eventName eventName
/// @param params params: NSArray, NSString, NSDictionary, NSNumber
- (void)dispatchEvent:(NSString *)eventName params:(id _Nullable)params;

@end




NS_ASSUME_NONNULL_END


