//
//  JDBridgeManager.m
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


#import "JDBridgeManager.h"
#import "JDBridgePluginUtils.h"
#import <WebKit/WebKit.h>
#import "JDBridgeBasePlugin.h"
#import "JDBridgeManagerPrivate.h"
#import "JDBridgeBasePluginPrivate.h"
#import "_jdbridge.h"

#define SuppressPerformSelectorLeakWarning(Stuff) \
do { \
_Pragma("clang diagnostic push") \
_Pragma("clang diagnostic ignored \"-Warc-performSelector-leaks\"") \
Stuff; \
_Pragma("clang diagnostic pop") \
} while (0)

static NSString *KJDBridgeDefaultPlugin = @"JDBridgeDefaultPlugin";

static NSString *KInjectJS = @";(function(){if(window.XWebView===undefined){window.XWebView={};window.XWebView.callNative=function(module,method,params,callbackName,callbackId){window.webkit.messageHandlers.XWebView.postMessage({'plugin':module,'method':method,'params':params,'callbackName':callbackName,'callbackId':callbackId})};window.XWebView._callNative=function(jsonstring){window.webkit.messageHandlers.XWebView.postMessage(jsonstring)}}})();";

static NSString *KJDBridgeInnerMethod = @"window.JDBridge && window.JDBridge._handleRequestFromNative && window.JDBridge._handleRequestFromNative";

@interface JDBridgeMessageHandler : NSObject<WKScriptMessageHandler>

@property (nonatomic, strong)NSMutableDictionary        *jdBridgePluginMap;
@property (nonatomic, weak)id<WKScriptMessageHandler>    jdBridgeDelegate;
@property (nonatomic, weak)id<JDBridgeInnerProtocol>     jdBridgeInnerDelegate;
@property (nonatomic, strong)JDBridgeBasePlugin          *defaultPlugin;

@end

#pragma mark --- 全局配置(新增,默认值 = 原有行为)

static NSArray<NSString *> *QX_TrustedHosts = nil;
static BOOL QX_BlockSubFrameCalls = NO;
static BOOL QX_LogEnabled = NO;

/// 内部通道(桥初始化、JS 回包),任何配置下都不拦
static NSString *const QX_InternalPluginName = @"_jdbridge";
/// 页面未授权调用(新增错误码,与 QXBridgeErrorCode.forbidden 一致)
static NSInteger const QX_ErrorCodeForbidden = 1006;

/// host 是否命中可信域名(精确或子域名)
static BOOL QX_HostMatches(NSString *host, NSArray<NSString *> *trustedHosts) {
    NSString *lowerHost = host.lowercaseString;
    for (NSString *rawEntry in trustedHosts) {
        NSString *entry = [rawEntry.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([entry hasPrefix:@"*."]) {
            entry = [entry substringFromIndex:2];
        }
        if (entry.length == 0) {
            continue;
        }
        if ([lowerHost isEqualToString:entry] || [lowerHost hasSuffix:[@"." stringByAppendingString:entry]]) {
            return YES;
        }
    }
    return NO;
}

/// 本次调用是否放行。默认配置(无可信域名、不拦 iframe)恒为 YES。
static BOOL QX_IsCallAllowed(WKScriptMessage *message, NSString *pluginName, NSString **reason) {
    if ([pluginName isEqualToString:QX_InternalPluginName]) {
        return YES;
    }
    WKFrameInfo *frame = message.frameInfo;
    if (QX_BlockSubFrameCalls && frame && !frame.isMainFrame) {
        *reason = @"iframe 不允许调用原生能力";
        return NO;
    }
    NSArray<NSString *> *trustedHosts = QX_TrustedHosts;
    if (trustedHosts.count == 0) {
        return YES;
    }
    NSURL *url = frame.request.URL ?: message.webView.URL;
    if (url.isFileURL) {
        return YES;
    }
    if (url.host.length > 0 && QX_HostMatches(url.host, trustedHosts)) {
        return YES;
    }
    *reason = [NSString stringWithFormat:@"页面 %@ 不在可信域名内", url.host ?: @"(unknown)"];
    return NO;
}

@implementation JDBridgeMessageHandler
{
    WKUserContentController * _userContentController;
}


#pragma mark --- WKWebView javascript

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message{
    _userContentController = userContentController;
    if ([NSThread isMainThread]) {
        [self invokeJsMethodWithMessage:message];
    }
    else{
        dispatch_async(dispatch_get_main_queue(), ^{
            [self invokeJsMethodWithMessage:message];
        });
    }
    
}

- (void)invokeJsMethodWithMessage:(WKScriptMessage *)message{
    NSDictionary *body = message.body;
    if ([body isKindOfClass:[NSString class]]) {
        body = [JDBridgePluginUtils jsonStrToDictionary:(NSString *)body];
    }
    
    NSString *pluginName = nil;
    if ([JDBridgePluginUtils validateDictionary:body]) {
        pluginName = body[KJDBridgePlugin];
    }
    if ([JDBridgePluginUtils validateString:pluginName]) {
        [self invokeJsMethodWithBody:body message:message];
        return;
    }
    
    //maybe you have other choice!!!!
    if (self.jdBridgeDelegate && [self.jdBridgeDelegate respondsToSelector:@selector(userContentController:didReceiveScriptMessage:)]) {
        [self.jdBridgeDelegate userContentController:_userContentController didReceiveScriptMessage:message];
    }
}

- (void)invokeJsMethodWithBody:(NSDictionary *)body message:(WKScriptMessage *)message{
    NSString *pluginName = body[KJDBridgePlugin] ? body[KJDBridgePlugin] : @"";
    NSString *method = body[KJDBridgeMethod]?:body[KJDBridgeAction];
    NSDictionary *params = body[KJDBridgeParams];
    if ([params isKindOfClass:[NSString class]]) {//if js post a jsonString, try parse it!
        params = [JDBridgePluginUtils jsonStrToDictionary:(NSString *)params]?:body[KJDBridgeParams]; //if parse json fail，then keep it
    }
    
    JDBridgeCallBack *callback = [JDBridgeCallBack callback]; //once call one callback
    callback.message = message;
    id hasProgress = body[KJDBridgeHasProgress];
    callback.acceptsProgress = [hasProgress isKindOfClass:[NSNumber class]] && [hasProgress boolValue];

    // 新增:可信域名 / iframe 限制 + 调用日志。默认配置下 allowed 恒为 YES、不打日志,原有流程不变
    NSString *rejectReason = nil;
    BOOL allowed = QX_IsCallAllowed(message, pluginName, &rejectReason);
    if (QX_LogEnabled && ![pluginName isEqualToString:QX_InternalPluginName]) {
        NSURL *sourceURL = message.frameInfo.request.URL ?: message.webView.URL;
        NSLog(@"[QXBridge] %@.%@ host=%@ mainFrame=%d%@", pluginName, method ?: @"", sourceURL.host ?: @"", message.frameInfo.isMainFrame,
              allowed ? @"" : [NSString stringWithFormat:@" 拒绝: %@", rejectReason]);
    }
    if (!allowed) {
        if (callback.onFail) {
            callback.onFail(@{ @"code": @(QX_ErrorCodeForbidden), @"message": rejectReason ?: @"页面未授权调用原生能力" });
        }
        return;
    }

    JDBridgeBasePlugin *plugin = self.jdBridgePluginMap[pluginName];
    if (!plugin) {//first call bridge
        plugin = [[NSClassFromString(pluginName) alloc] init];
        // fix 未考虑swift
        // 在 App 主 Target
        if (plugin == nil) {
            NSString *moduleName = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleName"];
            NSString *fullClassName = [NSString stringWithFormat:@"%@.%@", moduleName, pluginName];
            Class cls = NSClassFromString(fullClassName);
            plugin = [[cls alloc] init];
        }

        // no plugin named "pluginName"
        if (!plugin || ![plugin isKindOfClass:[JDBridgeBasePlugin class]]) {
            // when met invalid plugin, then we set default plugin here! make sure user setting first
            plugin = self.defaultPlugin?:self.jdBridgePluginMap[KJDBridgeDefaultPlugin];
            [plugin inValidBridgeCallBack:callback message:@"plugin not found"];
            return;
        }
        
        //just do it once
        if ([JDBridgePluginUtils validateString:pluginName]) {
            self.jdBridgePluginMap[pluginName] = plugin;
        }
    }
    
    if ([plugin isKindOfClass:[_jdbridge class]]) {
        [(_jdbridge *)plugin setJDBridgeDelegate:self.jdBridgeInnerDelegate];
    }
    
    if ([plugin respondsToSelector:@selector(excute:params:callback:)]) {
        BOOL isInvoked = [plugin excute:method params:params callback:callback];
        if (!isInvoked) {
            [plugin inValidBridgeCallBack:callback message:@"plugin not found"];
        }
    }
}

//lazy load
- (NSMutableDictionary *)jdBridgePluginMap{
    if (!_jdBridgePluginMap) {
        _jdBridgePluginMap = [NSMutableDictionary dictionary];
        _jdBridgePluginMap[KJDBridgeDefaultPlugin] = [JDBridgeBasePlugin new];
    }
    return _jdBridgePluginMap;
}

@end


@interface JDBridgeManager ()<JDBridgeInnerProtocol>

@property (nonatomic, weak)WKWebView                    *jdBridgeWebView;
@property (nonatomic, strong)NSMutableArray             *jdBridgeHandlers;
@property (nonatomic, strong)JDBridgeMessageHandler     *jdBridgeMessageHandler;
@property (nonatomic, strong)NSMutableDictionary        *nativeCallbackMap;
@property (nonatomic, strong)NSMutableDictionary        *nativeProgressMap;
@property (nonatomic, strong)NSMutableArray             *nativeCallJsQueue;

@end

@implementation JDBridgeManager
{
    NSInteger                  _callbackId;
    BOOL                       _jsInit;
}

#pragma mark --- 全局配置读写(新增)

+ (NSArray<NSString *> *)qx_trustedHosts {
    return QX_TrustedHosts ?: @[];
}

+ (void)setQx_trustedHosts:(NSArray<NSString *> *)qx_trustedHosts {
    QX_TrustedHosts = [qx_trustedHosts copy];
}

+ (BOOL)qx_blockSubFrameCalls {
    return QX_BlockSubFrameCalls;
}

+ (void)setQx_blockSubFrameCalls:(BOOL)qx_blockSubFrameCalls {
    QX_BlockSubFrameCalls = qx_blockSubFrameCalls;
}

+ (BOOL)qx_logEnabled {
    return QX_LogEnabled;
}

+ (void)setQx_logEnabled:(BOOL)qx_logEnabled {
    QX_LogEnabled = qx_logEnabled;
}

+ (nullable JDBridgeManager *)bridgeForWebView:(WKWebView *)webView{
    if (webView && [webView isKindOfClass:[WKWebView class]]) {
        return [[[self class] alloc] initWithWebView:webView];
    }
    else{
        return nil;//only support wkwebview
    }
}

- (void)dealloc{
    [self _removeAllScripts];
    [self _unregisterScriptMessageHandler];
}

- (void)setJdBridgeDelegate:(id<WKScriptMessageHandler>)jdBridgeDelegate{
    _jdBridgeMessageHandler.jdBridgeDelegate = jdBridgeDelegate;
}

- (instancetype)initWithWebView:(WKWebView *)webView{
    if (self = [super init]) {
        _jdBridgeWebView = webView;
        _jdBridgeHandlers = [NSMutableArray arrayWithObjects:@"XWebView",@"JDBridge", nil];
        _jdBridgeMessageHandler = [JDBridgeMessageHandler new];
        _jdBridgeMessageHandler.jdBridgeInnerDelegate = (id<JDBridgeInnerProtocol>)self;
        [self _initializeJSBridge];
    }
    return self;
}

- (void)addScriptMessageHandlers:(NSArray *)messageHanders {
    NSArray *moduleArr = [self.jdBridgeHandlers copy];
    if(messageHanders) {
        for (NSString *handlerName in messageHanders) {
            if(![moduleArr containsObject:handlerName]) {
                [self.jdBridgeHandlers addObject:handlerName];
            }
        }
    }
    [self _registerMessageHandlers];
}

- (void)_registerScriptMessageHandler {
    for (NSString *moduleName in self.jdBridgeHandlers) {
        [_jdBridgeWebView.configuration.userContentController addScriptMessageHandler:self.jdBridgeMessageHandler name:moduleName];
    }
}

- (void)_unregisterScriptMessageHandler {
    for (NSString *moduleName in self.jdBridgeHandlers) {
        [_jdBridgeWebView.configuration.userContentController removeScriptMessageHandlerForName:moduleName];
    }
}

- (void)unregisterScriptMessageHandler{
    [self _unregisterScriptMessageHandler];
}


- (void)_initializeJSBridge{
    [self _registerMessageHandlers];
    [self _addUserScript:KInjectJS // we inject some javascript to unify iOS&Android
             injectTime:WKUserScriptInjectionTimeAtDocumentStart
       forMainFrameOnly:NO];
}

- (void)_registerMessageHandlers{
    @try {
        [self _unregisterScriptMessageHandler];// if you add handlers repeatlly, it will be crash.
        [self _registerScriptMessageHandler];
    }
    @catch (NSException *exception) {
        NSLog(@"attempt to add scripthandler existed!");
    }
}

#pragma mark -- Userscript

- (void)addUserScript:(NSString *)userScript
           injectTime:(WKUserScriptInjectionTime)injectTime
     forMainFrameOnly:(BOOL)forMainFrameOnly{
    [self _addUserScript:userScript injectTime:injectTime forMainFrameOnly:forMainFrameOnly];
}

- (void)_addUserScript:(NSString *)userScript
           injectTime:(WKUserScriptInjectionTime)injectTime
     forMainFrameOnly:(BOOL)forMainFrameOnly{
    WKUserScript *xscript = [[WKUserScript alloc] initWithSource:userScript
                                                   injectionTime:injectTime
                                                forMainFrameOnly:forMainFrameOnly];
    [self.jdBridgeWebView.configuration.userContentController addUserScript:xscript];
}

- (void)_removeAllScripts{
    [_jdBridgeWebView.configuration.userContentController removeAllUserScripts];
}

#pragma mark -- js plugin

- (NSMutableDictionary *)nativeCallbackMap{
    if (!_nativeCallbackMap) {
        _nativeCallbackMap = [NSMutableDictionary dictionary];
    }
    return _nativeCallbackMap;
}

- (NSMutableDictionary *)nativeProgressMap{
    if (!_nativeProgressMap) {
        _nativeProgressMap = [NSMutableDictionary dictionary];
    }
    return _nativeProgressMap;
}

- (NSMutableArray *)nativeCallJsQueue{
    if (!_nativeCallJsQueue) {
        _nativeCallJsQueue = [NSMutableArray array];
    }
    return _nativeCallJsQueue;
}

- (void)resetJsContext{
    _jsInit = NO;
    [self.nativeCallbackMap removeAllObjects];
}

- (void)registerDefaultPlugin:(JDBridgeBasePlugin *)defaultPlugin{
    _jdBridgeMessageHandler.defaultPlugin = defaultPlugin;
}


/// 注册指定名称插件
- (void)registerPluginWithName:(NSString *)pluginName
                        plugin:(JDBridgeBasePlugin *)plugin {
    _jdBridgeMessageHandler.jdBridgePluginMap[pluginName] = plugin;
}
/// 卸载插件
- (void)unregisterPluginWithName:(NSString *)pluginName {
    [_jdBridgeMessageHandler.jdBridgePluginMap removeObjectForKey:pluginName];
}



- (void)callDefaultPluginWithParams:(id)message
                             callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback{
    [self callJSWithPluginName:nil params:message callback:callback];
}

- (void)callJSWithPluginName:(NSString *)pluginName
                      params:(id)message
                    callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback{
    [self callJSWithPluginName:pluginName params:message progress:nil callback:callback];
}

- (void)callJSWithPluginName:(NSString *)pluginName
                      params:(id)message
                    progress:(nullable void(^)(id _Nullable obj))progress
                    callback:(void(^)(id _Nullable obj, NSError * _Nullable error))callback{
    NSString *eventKey = [NSString stringWithFormat:@"n2js_%@", @(_callbackId++)];
    NSDictionary *dic = @{
        KJDBridgeStatus:     @"0",
        KJDBridgeParams:     message?:@"",
        KJDBridgeMsg:        @"",
        KJDBridgePlugin:     pluginName?:@"",
        KJDBridgeCallbackId: eventKey
    };
    if (!_jsInit) {
        self.nativeCallbackMap[eventKey] = callback;
        self.nativeProgressMap[eventKey] = progress;
        [self.nativeCallJsQueue addObject:dic];
        return;
    }
    
    [self processNativeCallJsWithParams:dic];
}

- (void)processNativeCallJsWithParams:(NSDictionary *)params{
    NSString *str = [JDBridgePluginUtils serializeMessage:params];
    if (!str) {
        return;
    }
    NSString *callBackStr = [NSString stringWithFormat:@"%@(\'%@\')",KJDBridgeInnerMethod,str];
    [_jdBridgeWebView evaluateJavaScript:callBackStr completionHandler:nil];
}


- (void)sendPageEventForPlugin:(NSString *)pluginName params:(NSDictionary *)params {
    // 新页面订阅属于当前文档。临时导航时旧文档仍可能保留，不可把事件转交下一页。
    [self processNativeCallJsWithParams:@{
        KJDBridgeStatus: @"0",
        KJDBridgeParams: params,
        KJDBridgeMsg: @"",
        KJDBridgePlugin: pluginName,
        KJDBridgeCallbackId: [NSString stringWithFormat:@"n2js_%@", @(_callbackId++)]
    }];
}

#pragma mark -- js event

- (void)dispatchEvent:(NSString *)eventName{
    [self dispatchEvent:eventName params:nil];
}

- (void)dispatchEvent:(NSString *)eventName params:(id _Nullable)params{
    id detail = nil;
    if ([params isKindOfClass:[NSString class]] || [params isKindOfClass:[NSNumber class]]) {
        detail = params;
    }
    else if (![NSJSONSerialization isValidJSONObject:params]){
        detail = [params description];
    }
    else{
        detail = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:nil] encoding:NSUTF8StringEncoding];
    }
    
    NSString *eventjs = [NSString stringWithFormat:@";(function(){var jdbridgeEvent = new CustomEvent('%@', {'detail': %@}); window.dispatchEvent(jdbridgeEvent);})()", eventName, detail];
    [self.jdBridgeWebView evaluateJavaScript:eventjs completionHandler:nil];
}

#pragma mark -- JDBridgeInnerProtocol

- (void)jsbridgeInit{
    _jsInit = YES;
    if (self.nativeCallJsQueue.count>0) {
        for (NSDictionary *dic in self.nativeCallJsQueue) {
            [self processNativeCallJsWithParams:dic];
        }
    }
}

- (void)jsbridgeResponseWithCallbackId:(NSString *)callbackId params:(id)params error:(NSError *)error{
    if (![JDBridgePluginUtils validateString:callbackId]) {
        return;
    }
    BOOL complete = [params[KJDBridgeComplete] boolValue];
    if (!complete) {
        void(^progressBlock)(id _Nullable obj) = self.nativeProgressMap[callbackId];
        if (progressBlock) {
            progressBlock(params[KJDBridgeData]);
        }
    }
    if (complete) {
        void(^block)(id _Nullable obj, NSError * _Nullable error) = self.nativeCallbackMap[callbackId];
        if (block) {
            block(params[KJDBridgeData], error);
        }
        [self.nativeCallbackMap removeObjectForKey:callbackId];
        [self.nativeProgressMap removeObjectForKey:callbackId];
    }
}

@end

