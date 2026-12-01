#import <Foundation/Foundation.h>

// 采样与日志配置的唯一来源。
FOUNDATION_EXPORT NSTimeInterval const powerprobe_sampleInterval;
FOUNDATION_EXPORT NSString * const powerprobe_logDirName;
FOUNDATION_EXPORT NSString * const powerprobe_logFileName;

// 抖音优化 dylib 的版本特征串。
FOUNDATION_EXPORT NSString * const powerprobe_markerPoll;
FOUNDATION_EXPORT NSString * const powerprobe_markerPollPatched;
FOUNDATION_EXPORT NSString * const powerprobe_markerGlassDisabled;
FOUNDATION_EXPORT NSString * const powerprobe_markerRemoteDisabled;
