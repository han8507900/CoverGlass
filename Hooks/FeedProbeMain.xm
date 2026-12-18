#import "FeedProbeMonitor.h"
#import <UIKit/UIKit.h>

// ============================================================
// FeedProbe —— 只读诊断探针
// 只 hook 系统 UIKit 方法，先 %orig 再记录，绝不改变抖音行为。
// 目的：记录「用户上滑 → 是否到底 → 有没有新数据进来」时间线。
// ============================================================

// 1) 滚动位置变化：判断用户是否在翻页、是否滑到底部
%hook UIScrollView
- (void)setContentOffset:(CGPoint)offset {
    %orig;
    [FeedProbeMonitor feedprobe_noteScroll:self];
}
- (void)setContentOffset:(CGPoint)offset animated:(BOOL)animated {
    %orig;
    [FeedProbeMonitor feedprobe_noteScroll:self];
}
%end

// 2) 数据到达：判断有没有新视频被加载进来
%hook UICollectionView
- (void)reloadData {
    %orig;
    [FeedProbeMonitor feedprobe_noteReload:self];
}
- (void)insertItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    %orig;
    [FeedProbeMonitor feedprobe_noteInsert:self count:indexPaths.count];
}
%end

// 3) 启动时启动探针（通知 + 兜底延迟双触发，dispatch_once 保证一次）
%ctor {
    @autoreleasepool {
        void (^startBlock)(void) = ^{ [FeedProbeMonitor feedprobe_start]; };
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                   usingBlock:^(NSNotification *n) { startBlock(); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), startBlock);
    }
}
