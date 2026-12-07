#import "AxsCovertCamController.h"
#import "AxsCovertCamConfig.h"
#import "AxsCovertCamRecorder.h"
#import "AxsCovertCamGestureHandler.h"
#import <objc/runtime.h>
#import <stdarg.h>

// =============================================================================
//  日志
// =============================================================================

static NSString *const axs_covertcam_logPath = @"/var/mobile/Library/CovertCam.log";

static void axs_covertcam_log(NSString *format, ...) {
    if (!format.length) return;
    va_list ap;
    va_start(ap, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date].description, message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:axs_covertcam_logPath];
    if (!handle) { [data writeToFile:axs_covertcam_logPath atomically:NO]; return; }
    @try { [handle seekToEndOfFile]; [handle writeData:data]; } @catch (__unused NSException *e) {}
    [handle closeFile];
}

// =============================================================================
//  音量键候选方法运行时挂接
//
//  iOS 各版本 SpringBoard 处理硬件音量键的私有 selector 不固定。这里不显式 %hook
//  任何私有类，而是在运行时对候选 selector 做存在性探测：存在才替换实现，
//  不存在则跳过并写日志，避免编译期前向声明类/方法不存在导致的编译错误。
// =============================================================================

// direction: 0 = 音量上, 1 = 音量下；event: 0 = 按下, 1 = 抬起
static NSDictionary<NSString *, NSDictionary *> *axs_covertcam_volumeCandidates(void) {
    return @{
        @"volumeUpButtonPressed:":      @{@"direction": @0, @"event": @0},
        @"volumeUpButtonDown:":         @{@"direction": @0, @"event": @0},
        @"handleVolumeUp:":             @{@"direction": @0, @"event": @0},
        @"volumeUp":                    @{@"direction": @0, @"event": @0},
        @"volumeUpButtonUp:":            @{@"direction": @0, @"event": @1},
        @"volumeUpButtonReleased:":      @{@"direction": @0, @"event": @1},
        @"volumeDownButtonPressed:":    @{@"direction": @1, @"event": @0},
        @"volumeDownButtonDown:":       @{@"direction": @1, @"event": @0},
        @"handleVolumeDown:":           @{@"direction": @1, @"event": @0},
        @"volumeDown":                  @{@"direction": @1, @"event": @0},
        @"volumeDownButtonUp:":         @{@"direction": @1, @"event": @1},
        @"volumeDownButtonReleased:":   @{@"direction": @1, @"event": @1},
    };
}

static NSMutableDictionary<NSString *, NSValue *> *axs_covertcam_origImpMap(void) {
    static NSMutableDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ map = [NSMutableDictionary dictionary]; });
    return map;
}

static void axs_covertcam_volumeBridge(id self, SEL _cmd, id arg) {
    NSString *name = NSStringFromSelector(_cmd);

    NSValue *impValue = axs_covertcam_origImpMap()[name];
    if (impValue) {
        IMP orig = impValue.pointerValue;
        @try {
            typedef void (*axs_covertcam_msgFn)(id, SEL, id);
            ((axs_covertcam_msgFn)orig)(self, _cmd, arg);
        } @catch (__unused NSException *e) {
        }
    }

    NSDictionary *meta = axs_covertcam_volumeCandidates()[name];
    if (!meta) return;
    NSInteger direction = [meta[@"direction"] integerValue];
    NSInteger event = [meta[@"event"] integerValue];

    AxsCovertCamGestureHandler *handler =
        [AxsCovertCamGestureHandler axs_covertcam_sharedHandler];
    if (direction == 0) {
        if (event == 0) [handler axs_covertcam_pressVolumeUp];
        else [handler axs_covertcam_releaseVolumeUp];
    } else {
        if (event == 0) [handler axs_covertcam_pressVolumeDown];
        else [handler axs_covertcam_releaseVolumeDown];
    }
}

static void axs_covertcam_installVolumeHooks(void) {
    Class springBoard = NSClassFromString(@"SpringBoard");
    if (!springBoard) {
        axs_covertcam_log(@"[hook] 未找到 SpringBoard 类");
        return;
    }

    NSDictionary *candidates = axs_covertcam_volumeCandidates();
    NSMutableArray *hit = [NSMutableArray array];
    NSMutableArray *miss = [NSMutableArray array];

    [candidates enumerateKeysAndObjectsUsingBlock:^(NSString *selName, NSDictionary *meta, BOOL *stop) {
        SEL sel = NSSelectorFromString(selName);
        Method method = class_getInstanceMethod(springBoard, sel);
        if (!method) {
            [miss addObject:selName];
            return;
        }
        IMP orig = method_getImplementation(method);
        axs_covertcam_origImpMap()[selName] = [NSValue valueWithPointer:orig];
        method_setImplementation(method, (IMP)axs_covertcam_volumeBridge);
        [hit addObject:selName];
    }];

    axs_covertcam_log(@"[hook] 音量键命中: %@", hit);
    axs_covertcam_log(@"[hook] 音量键未命中: %@", miss);
}

// =============================================================================
//  Darwin 通知外部触发通道
//  可由 Activator / 其他手势插件 / 命令行通过 notify post 触发，便于在音量键
//  hook 未命中时先验证录制链路。
// =============================================================================

static NSString *const AxsCovertCamNotifyToggle = @"com.axs.covertcam.toggle";
static NSString *const AxsCovertCamNotifyStart  = @"com.axs.covertcam.start";
static NSString *const AxsCovertCamNotifyStop   = @"com.axs.covertcam.stop";

static void axs_covertcam_notifyObserver(CFNotificationCenterRef center, void *observer,
                                       CFStringRef name, const void *object,
                                       CFDictionaryRef info) {
    NSString *note = (__bridge NSString *)name;
    AxsCovertCamRecorder *recorder = [AxsCovertCamRecorder axs_covertcam_sharedRecorder];
    if ([note isEqualToString:AxsCovertCamNotifyToggle]) {
        [recorder axs_covertcam_toggleRecording];
    } else if ([note isEqualToString:AxsCovertCamNotifyStart]) {
        [recorder axs_covertcam_startRecording];
    } else if ([note isEqualToString:AxsCovertCamNotifyStop]) {
        [recorder axs_covertcam_stopRecording];
    }
}

static void axs_covertcam_installNotifications(void) {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, axs_covertcam_notifyObserver,
        (__bridge CFStringRef)AxsCovertCamNotifyToggle, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(center, NULL, axs_covertcam_notifyObserver,
        (__bridge CFStringRef)AxsCovertCamNotifyStart, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(center, NULL, axs_covertcam_notifyObserver,
        (__bridge CFStringRef)AxsCovertCamNotifyStop, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

@implementation AxsCovertCamController

+ (void)axs_covertcam_install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 先读一次配置快照；hook 与手势都只读快照，不写默认值。
        [AxsCovertCamConfig axs_covertcam_shared];
        axs_covertcam_installNotifications();
        axs_covertcam_installVolumeHooks();
        axs_covertcam_log(@"[install] CovertCam 已注入 SpringBoard");
    });
}

@end
