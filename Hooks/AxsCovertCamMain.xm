// =============================================================================
//  AxsCovertCamMain.xm — 隐私相机（SpringBoard 注入，rootless / roothide）
//
//  分层：
//    1. AxsCovertCamController：安装配置快照、Darwin 通知触发、音量键候选方法探测挂接。
//    2. AxsCovertCamGestureHandler：音量键手势状态机（双击 / 长按 / 组合）。
//    3. AxsCovertCamRecorder：独立 AVCaptureSession 采集、落盘、震动反馈。
//
//  安全边界：不对运行时不确定是否存在的私有类做编译期 %hook；音量键方法全部在
//  运行时按 selector 存在性探测后再 swizzle。AVCaptureSession 为公开 SDK 类，
//  可直接 hook。
// =============================================================================

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "AxsCovertCamConfig.h"
#import "AxsCovertCamController.h"
#import "AxsCovertCamRecorder.h"

// 录制中拦截系统对 session 的 stopRunning，避免锁屏 / 后台挂起时被系统断流；
// 插件自身停止流程会先把 isRecording 置 NO，再走原生 stopRunning，不受影响。
%hook AVCaptureSession

- (void)stopRunning {
    if ([[AxsCovertCamRecorder axs_covertcam_sharedRecorder] axs_covertcam_isRecording]) {
        return;  // 录制中：拦截，不放行
    }
    %orig;
}

%end

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [AxsCovertCamController axs_covertcam_install];
}

%end

%ctor {
    @autoreleasepool {
        [AxsCovertCamController axs_covertcam_install];
    }
}
