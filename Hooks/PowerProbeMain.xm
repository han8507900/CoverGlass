#import "PowerProbeMonitor.h"
#import <UIKit/UIKit.h>

// 不 hook 任何抖音业务方法，只在进程启动后启动采样器。
// 用通知 + 兜底延迟双触发，dispatch_once 保证只启动一次。
%ctor {
    @autoreleasepool {
        void (^powerprobeStartBlock)(void) = ^{
            [PowerProbeMonitor powerprobe_start];
        };
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        powerprobeStartBlock();
                    }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), powerprobeStartBlock);
    }
}
