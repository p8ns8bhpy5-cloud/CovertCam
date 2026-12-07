#import "AxsCovertCamGestureHandler.h"
#import "AxsCovertCamConfig.h"
#import "AxsCovertCamRecorder.h"
#import <stdarg.h>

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

// 手势类型（与面板 RadioGroup 一致）
typedef NS_ENUM(NSInteger, AxsCovertCamGesture) {
    AxsCovertCamGestureDoubleTapDown = 0,  // 双击音量下
    AxsCovertCamGestureLongPressDown  = 1,  // 长按音量下
    AxsCovertCamGestureDoubleTapUp   = 2,  // 双击音量上
    AxsCovertCamGestureBothButtons   = 3,  // 上 + 下 同按
};

static const NSTimeInterval kDoubleTapWindow = 0.40;
static const NSTimeInterval kLongPressDelay  = 0.60;
static const NSTimeInterval kComboWindow     = 0.25;

@interface AxsCovertCamGestureHandler ()
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) NSTimeInterval lastDownPress;
@property (nonatomic, assign) NSTimeInterval lastUpPress;
@property (nonatomic, assign) NSTimeInterval comboDownTime;
@property (nonatomic, assign) NSTimeInterval comboUpTime;
@property (nonatomic, strong) dispatch_source_t longPressTimer;
@property (nonatomic, assign) BOOL longPressFired;
@end

@implementation AxsCovertCamGestureHandler

+ (instancetype)axs_covertcam_sharedHandler {
    static AxsCovertCamGestureHandler *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.axs.covertcam.gesture", DISPATCH_QUEUE_SERIAL);
        _lastDownPress = 0;
        _lastUpPress = 0;
        _comboDownTime = 0;
        _comboUpTime = 0;
        _longPressFired = NO;
    }
    return self;
}

- (AxsCovertCamGesture)axs_covertcam_currentGesture {
    NSInteger g = [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_integerForKey:@"gesture" defaultValue:0];
    if (g < 0 || g > 3) g = 0;
    return (AxsCovertCamGesture)g;
}

- (BOOL)axs_covertcam_enabled {
    return [[AxsCovertCamConfig axs_covertcam_shared] axs_covertcam_isEnabled];
}

- (void)axs_covertcam_fireToggle {
    if (![self axs_covertcam_enabled]) {
        axs_covertcam_log(@"[gesture] 插件未启用，忽略触发");
        return;
    }
    axs_covertcam_log(@"[gesture] 触发录像开关");
    [[AxsCovertCamRecorder axs_covertcam_sharedRecorder] axs_covertcam_toggleRecording];
}

#pragma mark - 按下

- (void)axs_covertcam_pressVolumeUp {
    dispatch_async(self.queue, ^{
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        AxsCovertCamGesture gesture = [self axs_covertcam_currentGesture];

        switch (gesture) {
            case AxsCovertCamGestureDoubleTapUp: {
                if (now - self.lastUpPress <= kDoubleTapWindow) {
                    self.lastUpPress = 0;
                    [self axs_covertcam_fireToggle];
                } else {
                    self.lastUpPress = now;
                }
                break;
            }
            case AxsCovertCamGestureBothButtons: {
                self.comboUpTime = now;
                if (now - self.comboDownTime <= kComboWindow) {
                    self.comboUpTime = 0;
                    self.comboDownTime = 0;
                    [self axs_covertcam_fireToggle];
                }
                break;
            }
            default:
                break;
        }
    });
}

- (void)axs_covertcam_pressVolumeDown {
    dispatch_async(self.queue, ^{
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        AxsCovertCamGesture gesture = [self axs_covertcam_currentGesture];

        switch (gesture) {
            case AxsCovertCamGestureDoubleTapDown: {
                if (now - self.lastDownPress <= kDoubleTapWindow) {
                    self.lastDownPress = 0;
                    [self axs_covertcam_fireToggle];
                } else {
                    self.lastDownPress = now;
                }
                break;
            }
            case AxsCovertCamGestureLongPressDown: {
                if (self.longPressFired) break;
                [self axs_covertcam_armLongPress];
                break;
            }
            case AxsCovertCamGestureBothButtons: {
                self.comboDownTime = now;
                if (now - self.comboUpTime <= kComboWindow) {
                    self.comboUpTime = 0;
                    self.comboDownTime = 0;
                    [self axs_covertcam_fireToggle];
                }
                break;
            }
            default:
                break;
        }
    });
}

#pragma mark - 抬起

- (void)axs_covertcam_releaseVolumeUp {
    dispatch_async(self.queue, ^{
        self.comboUpTime = 0;
    });
}

- (void)axs_covertcam_releaseVolumeDown {
    dispatch_async(self.queue, ^{
        [self axs_covertcam_disarmLongPress];
        self.longPressFired = NO;
        self.comboDownTime = 0;
    });
}

#pragma mark - 长按定时器

- (void)axs_covertcam_armLongPress {
    [self axs_covertcam_disarmLongPress];
    __weak typeof(self) weakSelf = self;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.queue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, kLongPressDelay * NSEC_PER_SEC),
                              DISPATCH_TIME_FOREVER, 0.1 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!strongSelf.longPressFired) {
            strongSelf.longPressFired = YES;
            [strongSelf axs_covertcam_fireToggle];
        }
    });
    self.longPressTimer = timer;
    dispatch_resume(timer);
}

- (void)axs_covertcam_disarmLongPress {
    if (self.longPressTimer) {
        dispatch_source_cancel(self.longPressTimer);
        self.longPressTimer = nil;
    }
}

@end
