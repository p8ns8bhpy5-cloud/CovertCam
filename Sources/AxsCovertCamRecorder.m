#import "AxsCovertCamRecorder.h"
#import "AxsCovertCamConfig.h"
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <stdarg.h>

// =============================================================================
//  日志：写到 /var/mobile/Library/CovertCam.log，便于真机排查授权 / 设备 / 落盘问题。
// =============================================================================

static NSString *const AxsCovertCamLogPath = @"/var/mobile/Library/CovertCam.log";

static void axs_covertcam_log(NSString *format, ...) {
    if (!format.length) return;
    va_list ap;
    va_start(ap, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);

    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date].description, message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:AxsCovertCamLogPath];
    if (!handle) {
        [data writeToFile:AxsCovertCamLogPath atomically:NO];
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:data];
    } @catch (__unused NSException *e) {
    }
    [handle closeFile];
}

// =============================================================================
//  采集引擎实现
// =============================================================================

@interface AxsCovertCamRecorder () <AVCaptureFileOutputRecordingDelegate>
@property (nonatomic, strong) dispatch_queue_t sessionQueue;
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) AVCaptureDeviceInput *videoInput;
@property (nonatomic, strong) AVCaptureDeviceInput *audioInput;
@property (nonatomic, strong) AVCaptureMovieFileOutput *movieOutput;
@property (atomic, assign, readwrite) BOOL axs_covertcam_isRecording;
@property (nonatomic, strong) UIImpactFeedbackGenerator *feedbackGenerator;
@end

@implementation AxsCovertCamRecorder

+ (instancetype)axs_covertcam_sharedRecorder {
    static AxsCovertCamRecorder *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sessionQueue = dispatch_queue_create("com.axs.covertcam.session", DISPATCH_QUEUE_SERIAL);
        _feedbackGenerator = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleHeavy];
        [_feedbackGenerator prepare];
    }
    return self;
}

#pragma mark - 配置映射

- (AVCaptureDevicePosition)axs_covertcam_positionFromConfig {
    NSInteger pos = [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_integerForKey:@"cameraPosition" defaultValue:0];
    return pos == 1 ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack;
}

- (NSString *)axs_covertcam_presetFromConfig {
    NSInteger quality = [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_integerForKey:@"videoQuality" defaultValue:0];
    switch (quality) {
        case 1: return AVCaptureSessionPresetMedium;
        case 2: return AVCaptureSessionPresetLow;
        default: return AVCaptureSessionPresetHigh;
    }
}

- (BOOL)axs_covertcam_recordAudioFromConfig {
    return [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_boolForKey:@"recordAudio" defaultValue:YES];
}

- (BOOL)axs_covertcam_hapticFromConfig {
    return [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_boolForKey:@"hapticFeedback" defaultValue:YES];
}

#pragma mark - 对外接口

- (void)axs_covertcam_startRecording {
    dispatch_async(self.sessionQueue, ^{
        [self axs_covertcam_innerStart];
    });
}

- (void)axs_covertcam_stopRecording {
    dispatch_async(self.sessionQueue, ^{
        [self axs_covertcam_innerStop];
    });
}

- (void)axs_covertcam_toggleRecording {
    if (self.axs_covertcam_isRecording) {
        [self axs_covertcam_stopRecording];
    } else {
        [self axs_covertcam_startRecording];
    }
}

#pragma mark - 采集搭建

- (AVCaptureDevice *)axs_covertcam_videoDeviceForPosition:(AVCaptureDevicePosition)position {
    AVCaptureDeviceDiscoverySession *discovery =
        [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:
            @[AVCaptureDeviceTypeBuiltInWideAngleCamera,
              AVCaptureDeviceTypeBuiltInUltraWideCamera,
              AVCaptureDeviceTypeBuiltInTelephotoCamera]
        mediaType:AVMediaTypeVideo position:position];
    return discovery.devices.firstObject;
}

- (BOOL)axs_covertcam_activateAudioSessionWithRecordAudio:(BOOL)recordAudio {
    NSError *error = nil;
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    NSString *category = recordAudio ? AVAudioSessionCategoryPlayAndRecord
                                     : AVAudioSessionCategoryRecord;
    NSUInteger options = AVAudioSessionCategoryOptionMixWithOthers |
                         AVAudioSessionCategoryOptionAllowBluetooth;
    if (recordAudio) options |= AVAudioSessionCategoryOptionDefaultToSpeaker;
    [audioSession setCategory:category withOptions:options error:&error];
    if (error) {
        axs_covertcam_log(@"[audio] setCategory 失败: %@", error.localizedDescription);
        return NO;
    }
    [audioSession setActive:YES error:&error];
    if (error) {
        axs_covertcam_log(@"[audio] setActive 失败: %@", error.localizedDescription);
        return NO;
    }
    return YES;
}

- (void)axs_covertcam_innerStart {
    if (self.axs_covertcam_isRecording) {
        axs_covertcam_log(@"[start] 已在录制中，忽略重复启动");
        return;
    }

    // 权限检查：被系统拒绝/限制时直接退出，避免 session 空跑。
    AVAuthorizationStatus videoStatus =
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (videoStatus == AVAuthorizationStatusDenied ||
        videoStatus == AVAuthorizationStatusRestricted) {
        axs_covertcam_log(@"[start] 相机权限被拒绝/限制，无法录制");
        return;
    }

    BOOL recordAudio = [self axs_covertcam_recordAudioFromConfig];
    if (recordAudio) {
        AVAuthorizationStatus audioStatus =
            [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (audioStatus == AVAuthorizationStatusDenied ||
            audioStatus == AVAuthorizationStatusRestricted) {
            axs_covertcam_log(@"[start] 麦克风权限被拒绝，降级为纯视频");
            recordAudio = NO;
        }
    }

    // 未授权：先请求授权，回调里再继续启动。
    if (videoStatus == AVAuthorizationStatusNotDetermined ||
        (recordAudio &&
         [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] ==
             AVAuthorizationStatusNotDetermined)) {
        dispatch_semaphore_t sema = dispatch_semaphore_create(0);
        __block BOOL granted = YES;
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL ok) {
            granted = granted && ok;
            dispatch_semaphore_signal(sema);
        }];
        dispatch_semaphore_wait(sema, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
        if (recordAudio) {
            dispatch_semaphore_t semaAudio = dispatch_semaphore_create(0);
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL ok) {
                granted = granted && ok;
                dispatch_semaphore_signal(semaAudio);
            }];
            dispatch_semaphore_wait(semaAudio, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
        }
        if (!granted) {
            axs_covertcam_log(@"[start] 授权未通过，取消录制");
            return;
        }
    }

    if (![self axs_covertcam_setupSessionWithRecordAudio:recordAudio]) {
        return;
    }

    [self.session startRunning];
    if (!self.session.isRunning) {
        axs_covertcam_log(@"[start] session 未进入 running 状态");
        [self axs_covertcam_teardownSession];
        return;
    }

    NSURL *outputURL = [self axs_covertcam_outputFileURL];
    if (!outputURL) {
        axs_covertcam_log(@"[start] 无法创建输出文件路径");
        [self axs_covertcam_teardownSession];
        return;
    }

    [self.movieOutput startRecordingToOutputFileURL:outputURL recordingDelegate:self];
    self.axs_covertcam_isRecording = YES;
    axs_covertcam_log(@"[start] 已开始录制: %@", outputURL.path);
    [self axs_covertcam_fireHaptic];
}

- (BOOL)axs_covertcam_setupSessionWithRecordAudio:(BOOL)recordAudio {
    AVCaptureSession *session = [[AVCaptureSession alloc] init];
    session.sessionPreset = [self axs_covertcam_presetFromConfig];

    AVCaptureDevicePosition position = [self axs_covertcam_positionFromConfig];
    AVCaptureDevice *videoDevice = [self axs_covertcam_videoDeviceForPosition:position];
    if (!videoDevice) {
        axs_covertcam_log(@"[setup] 未找到可用摄像头 position=%ld", (long)position);
        return NO;
    }

    NSError *videoError = nil;
    AVCaptureDeviceInput *videoInput =
        [AVCaptureDeviceInput deviceInputWithDevice:videoDevice error:&videoError];
    if (videoError) {
        axs_covertcam_log(@"[setup] 视频输入创建失败: %@", videoError.localizedDescription);
        return NO;
    }
    if ([session canAddInput:videoInput]) {
        [session addInput:videoInput];
        self.videoInput = videoInput;
    } else {
        axs_covertcam_log(@"[setup] 无法加入视频输入");
        return NO;
    }

    self.audioInput = nil;
    if (recordAudio) {
        AVCaptureDevice *audioDevice =
            [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
        NSError *audioError = nil;
        AVCaptureDeviceInput *audioInput =
            [AVCaptureDeviceInput deviceInputWithDevice:audioDevice error:&audioError];
        if (audioError) {
            axs_covertcam_log(@"[setup] 音频输入创建失败: %@，降级纯视频",
                            audioError.localizedDescription);
        } else if ([session canAddInput:audioInput]) {
            [session addInput:audioInput];
            self.audioInput = audioInput;
        }
    }

    AVCaptureMovieFileOutput *movieOutput = [[AVCaptureMovieFileOutput alloc] init];
    // 限制单段时长由触发手势控制，这里不设上限；连接默认视频稳定化按系统默认。
    if ([session canAddOutput:movieOutput]) {
        [session addOutput:movieOutput];
        self.movieOutput = movieOutput;
    } else {
        axs_covertcam_log(@"[setup] 无法加入文件输出");
        return NO;
    }

    [self axs_covertcam_activateAudioSessionWithRecordAudio:recordAudio];
    self.session = session;
    return YES;
}

- (void)axs_covertcam_innerStop {
    if (!self.axs_covertcam_isRecording) {
        axs_covertcam_log(@"[stop] 当前未在录制，忽略");
        return;
    }
    self.axs_covertcam_isRecording = NO;
    [self axs_covertcam_teardownSession];

    axs_covertcam_log(@"[stop] 录制已停止");
    [self axs_covertcam_fireHaptic];
}

// 停止并释放 session / 输入 / 输出；失败回滚与正常停止共用。
- (void)axs_covertcam_teardownSession {
    if (self.movieOutput.isRecording) {
        [self.movieOutput stopRecording];
    }
    if (self.session.isRunning) {
        [self.session stopRunning];
    }
    self.session = nil;
    self.videoInput = nil;
    self.audioInput = nil;
    self.movieOutput = nil;
}

#pragma mark - 落盘路径

- (NSURL *)axs_covertcam_outputFileURL {
    NSString *folder = [[AxsCovertCamConfig axs_covertcam_shared]
        axs_covertcam_stringForKey:@"saveFolder" defaultValue:@"Camera"];
    folder = folder.lastPathComponent;  // 防止路径穿越，只取末级目录名
    if (folder.length == 0) folder = @"Camera";
    NSString *directory = [@"/var/mobile/Media" stringByAppendingPathComponent:folder];

    NSError *error = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
        withIntermediateDirectories:YES attributes:nil error:&error];
    if (error) {
        axs_covertcam_log(@"[path] 创建目录失败 %@: %@", directory, error.localizedDescription);
        return nil;
    }

    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss-SSS";
    NSString *name = [NSString stringWithFormat:@"CC-%@.mov",
                       [formatter stringFromDate:[NSDate date]]];
    return [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:name]];
}

#pragma mark - 反馈

- (void)axs_covertcam_fireHaptic {
    if (![self axs_covertcam_hapticFromConfig]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.feedbackGenerator impactOccurred];
        [self.feedbackGenerator prepare];
    });
}

#pragma mark - AVCaptureFileOutputRecordingDelegate

- (void)captureOutput:(AVCaptureFileOutput *)output
    didStartRecordingToOutputFileAtURL:(NSURL *)fileURL
        fromConnections:(NSArray<AVCaptureConnection *> *)connections {
    axs_covertcam_log(@"[delegate] 文件开始写入: %@", fileURL.path);
}

- (void)captureOutput:(AVCaptureFileOutput *)output
    didFinishRecordingToOutputFileAtURL:(NSURL *)outputFileURL
        fromConnections:(NSArray<AVCaptureConnection *> *)connections
                  error:(NSError *)error {
    if (error) {
        axs_covertcam_log(@"[delegate] 录制结束带错误: %@", error.localizedDescription);
    } else {
        axs_covertcam_log(@"[delegate] 文件已保存: %@", outputFileURL.path);
    }
}

@end
