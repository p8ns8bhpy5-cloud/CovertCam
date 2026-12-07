#pragma once

#import <Foundation/Foundation.h>

@interface AxsCovertCamConfig : NSObject
+ (instancetype)axs_covertcam_shared;
- (BOOL)axs_covertcam_isEnabled;
- (id)axs_covertcam_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (NSInteger)axs_covertcam_integerForKey:(NSString *)key defaultValue:(NSInteger)defaultValue;
- (BOOL)axs_covertcam_boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue;
- (NSString *)axs_covertcam_stringForKey:(NSString *)key defaultValue:(NSString *)defaultValue;
- (void)axs_covertcam_reload;
@end

// 配置项约定（面板与采集引擎共用同一套键名）
//
// enabled         BOOL    启用插件（默认 NO）
// cameraPosition  0/1     0 后置（默认） / 1 前置
// videoQuality    0/1/2   0 高清（默认） / 1 中等 / 2 低清
// recordAudio     BOOL    同时录制音频（默认 YES）
// hapticFeedback  BOOL    启停时震动反馈（默认 YES）
// gesture         0..3   0 双击音量下（默认） / 1 长按音量下 / 2 双击音量上 / 3 上下同按
// saveFolder      string  媒体保存目录名，位于 /var/mobile/Media/ 下（默认 Camera）
