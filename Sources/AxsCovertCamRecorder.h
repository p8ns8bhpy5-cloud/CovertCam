#pragma once

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

// 隐私相机采集引擎（运行在被注入的常驻 SpringBoard 进程内）。
// 职责：创建独立 AVCaptureSession，按配置选择摄像头/画质/是否录音，
//       把录像写到 /var/mobile/Media/<saveFolder>/ 下；无预览界面，
//       启停仅以震动反馈作为静默确认。所有 session 操作都在内部串行队列上完成。
@interface AxsCovertCamRecorder : NSObject <AVCaptureFileOutputRecordingDelegate>

+ (instancetype)axs_covertcam_sharedRecorder;

@property (atomic, assign, readonly) BOOL axs_covertcam_isRecording;

// 以下接口均可在任意线程调用，内部会切到采集串行队列。
- (void)axs_covertcam_startRecording;
- (void)axs_covertcam_stopRecording;
- (void)axs_covertcam_toggleRecording;

@end
