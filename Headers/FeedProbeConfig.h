#import <Foundation/Foundation.h>

extern NSString * const feedprobe_logDirName;
extern NSString * const feedprobe_logFileName;

// 省电版 / 原版 dylib 识别标记
extern NSString * const feedprobe_markerSJJ;
extern NSString * const feedprobe_markerPollPatched;
extern NSString * const feedprobe_markerGlassDisabled;
extern NSString * const feedprobe_markerRemoteDisabled;

// 一个"翻页"手势后，等待新数据到达的最长观察窗口（秒）
extern NSTimeInterval const feedprobe_pageWatchTimeout;
// 判定为"接近底部"的剩余距离（点数，约 1.5 屏）
extern CGFloat const feedprobe_nearBottomPoints;
