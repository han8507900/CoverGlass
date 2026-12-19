#import "FeedProbeMonitor.h"
#import <UIKit/UIKit.h>

// ============================================================
// FeedProbe —— 只读诊断探针
// 只 hook 系统 UIKit 方法，先 %orig 再记录，绝不改变抖音行为。
// ============================================================

// 1) 任意滚动视图的位置变化（feed 可能是 UICollectionView / UITableView / 自定义）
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

// 2) 集合视图的数据到达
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

// 3) 表格视图的数据到达（强转为 UICollectionView 仅用于读取 frame/contentSize，安全）
%hook UITableView
- (void)reloadData {
    %orig;
    [FeedProbeMonitor feedprobe_noteReload:(UICollectionView *)self];
}
- (void)insertRowsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths withRowAnimation:(UITableViewRowAnimation)animation {
    %orig;
    [FeedProbeMonitor feedprobe_noteInsert:(UICollectionView *)self count:indexPaths.count];
}
%end

// 4) 上滑手势：捕捉"用户翻页"动作（touchesEnded 时 velocity.y 为负=向上滑）
%hook UIPanGestureRecognizer
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    %orig;
    [FeedProbeMonitor feedprobe_notePanGesture:self];
}
%end

// 5) 启动时启动探针（通知 + 兜底延迟双触发）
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
