#import "FeedReviveMonitor.h"
#import <UIKit/UIKit.h>

// ============================================================
// FeedRevive —— 只 hook 系统 UIKit 方法，先 %orig 再记录/判定。
// 不 hook 抖音任何私有方法，不改变滚动/数据行为本身。
// 唯一的"动作"是反射调用推荐流控制器 AWEFeedTableViewController 的无参 _loadMore
// （断流补拉 / v47 首屏预拉两种触发）。
// ============================================================

%hook UIScrollView
- (void)setContentOffset:(CGPoint)offset {
    %orig;
    [FeedReviveMonitor noteScroll:self];
}
- (void)setContentOffset:(CGPoint)offset animated:(BOOL)animated {
    %orig;
    [FeedReviveMonitor noteScroll:self];
}
%end

%hook UICollectionView
- (void)reloadData {
    %orig;
    [FeedReviveMonitor noteReload:self];
}
- (void)insertItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    %orig;
    [FeedReviveMonitor noteInsert:self count:indexPaths.count];
}
%end

%hook UITableView
- (void)reloadData {
    %orig;
    [FeedReviveMonitor noteReload:self];
}
- (void)insertRowsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths withRowAnimation:(UITableViewRowAnimation)animation {
    %orig;
    [FeedReviveMonitor noteInsert:self count:indexPaths.count];
}
%end

%ctor {
    @autoreleasepool {
        void (^startBlock)(void) = ^{ [FeedReviveMonitor start]; };
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                   usingBlock:^(NSNotification *n) { startBlock(); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), startBlock);
    }
}
