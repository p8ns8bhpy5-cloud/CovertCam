#pragma once

#import <Foundation/Foundation.h>

// 音量键手势状态机。按键按下/抬起事件由 hook 层归一化后喂给本类，
// 本类按面板配置的手势类型判定是否触发录像开关；不直接接触私有类。
@interface AxsCovertCamGestureHandler : NSObject

+ (instancetype)axs_covertcam_sharedHandler;

- (void)axs_covertcam_pressVolumeUp;
- (void)axs_covertcam_pressVolumeDown;
- (void)axs_covertcam_releaseVolumeUp;
- (void)axs_covertcam_releaseVolumeDown;

@end
