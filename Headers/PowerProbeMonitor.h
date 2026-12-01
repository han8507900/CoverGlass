#import <Foundation/Foundation.h>

@interface PowerProbeMonitor : NSObject

// 在抖音启动后调用一次，启动全局采样定时器。内部使用 dispatch_once 保证幂等。
+ (void)powerprobe_start;

@end
