#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface FeedProbeMonitor : NSObject

// 进程启动后调用一次：写会话快照、启动采样
+ (void)feedprobe_start;

// 由 hook 调用：主 feed 滚动位置变化
+ (void)feedprobe_noteScroll:(UIScrollView *)scrollView;

// 由 hook 调用：主 feed 数据刷新 / 插入
+ (void)feedprobe_noteReload:(UICollectionView *)collectionView;
+ (void)feedprobe_noteInsert:(UICollectionView *)collectionView count:(NSUInteger)count;

@end
