#import "AxsCovertCamConfig.h"
#import "AxsCovertCamPreferences.h"

@interface AxsCovertCamConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
@end

static void axs_covertcam_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    AxsCovertCamConfig *config = (__bridge AxsCovertCamConfig *)observer;
    dispatch_async(config.reloadQueue, ^{
        [config axs_covertcam_reload];
    });
}

@implementation AxsCovertCamConfig

+ (instancetype)axs_covertcam_shared {
    static AxsCovertCamConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.axs.covertcam.preferences", DISPATCH_QUEUE_SERIAL);
        [self axs_covertcam_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axs_covertcam_preferencesDidChange,
            (__bridge CFStringRef)AxsCovertCamPreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        dispatch_async(_reloadQueue, ^{ [self axs_covertcam_reload]; });
    }
    return self;
}

- (void)axs_covertcam_reload {
    self.snapshot = axs_covertcam_readPreferences();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AxsCovertCamPreferencesChanged object:self];
    });
}

- (id)axs_covertcam_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (NSInteger)axs_covertcam_integerForKey:(NSString *)key defaultValue:(NSInteger)defaultValue {
    id value = self.snapshot[key];
    if ([value isKindOfClass:[NSNumber class]]) return [value integerValue];
    return defaultValue;
}

- (BOOL)axs_covertcam_boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    id value = self.snapshot[key];
    if ([value isKindOfClass:[NSNumber class]]) return [value boolValue];
    return defaultValue;
}

- (NSString *)axs_covertcam_stringForKey:(NSString *)key defaultValue:(NSString *)defaultValue {
    id value = self.snapshot[key];
    if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
        return (NSString *)value;
    }
    return defaultValue;
}

- (BOOL)axs_covertcam_isEnabled {
    id value = [self axs_covertcam_valueForKey:@"enabled" defaultValue:@(NO)];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
