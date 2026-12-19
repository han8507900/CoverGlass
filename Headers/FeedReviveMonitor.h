#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface FeedReviveMonitor : NSObject

// 探针/自愈中心，单例方式由 +start 启动（上市后自动运行）
+ (void)start;

// hook 调用：主 feed 滚动位置变化
+ (void)noteScroll:(UIScrollView *)scrollView;
// hook 调用：数据到达（插入 cell）— 用于判断"是否还在正常加载"
+ (void)noteInsert:(UIView *)view count:(NSUInteger)count;
+ (void)noteReload:(UIView *)view;

@end
