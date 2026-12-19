#import "FeedProbeMonitor.h"
#import "FeedProbeConfig.h"
#import "FeedProbePaths.h"
#import <mach-o/dyld.h>
#import <UIKit/UIKit.h>
#import <stdatomic.h>

static NSString *feedprobe_session   = nil;
static NSString *feedprobe_logFile   = nil;

// 只记录主 feed 滚动容器：用几何特征（接近全屏高 + 可垂直滚动）识别，
// 避免记录评论区/搜索等其它 scrollView 造成噪声。
static NSUInteger feedprobe_feedTag  = 0;

// 节流：滚动事件最多 200ms 写一次
static NSTimeInterval feedprobe_lastScrollLog = 0;

// 采样定时器（强引用持有）
static dispatch_source_t feedprobe_timer = nil;
static dispatch_queue_t  feedprobe_queue = nil;

// ---- JSON 字符串转义 ----
static NSString *fpj(id obj) {
    if (obj == nil) return @"null";
    NSString *s = [NSString stringWithFormat:@"%@", obj];
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    return [NSString stringWithFormat:@"\"%@\"", s];
}

void feedprobe_appendLine(NSString *line) {
    if (!feedprobe_logFile) return;
    FILE *f = fopen([feedprobe_logFile fileSystemRepresentation], "a");
    if (!f) return;
    fprintf(f, "%s\n", [line UTF8String]);
    fclose(f);
}

static long long fpnow(void) {
    return (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

// ---- 扫描已加载的 dylib，识别装了哪些插件 + 抖音优化版本 ----
static NSDictionary *feedprobe_snapshot(void) {
    BOOL hasSJJ = NO, hasDYYY = NO, hasDySkin = NO;
    BOOL poll6k = NO, glassOff = NO, remoteOff = NO;
    NSMutableArray *dylibs = [NSMutableArray array];

    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *cname = _dyld_get_image_name(i);
        if (!cname) continue;
        NSString *path = [NSString stringWithUTF8String:cname];
        if ([path rangeOfString:@".dylib"].location == NSNotFound) continue;
        NSString *base = [path lastPathComponent];
        [dylibs addObject:base];

        NSData *data = [NSData dataWithContentsOfFile:path];
        if (!data || data.length < 100) continue;
        NSRange all = NSMakeRange(0, data.length);
        if ([data rangeOfData:[feedprobe_markerSJJ dataUsingEncoding:NSUTF8StringEncoding]
                      options:0 range:all].location != NSNotFound) {
            hasSJJ = YES;
            poll6k    = [data rangeOfData:[feedprobe_markerPollPatched dataUsingEncoding:NSUTF8StringEncoding] options:0 range:all].location != NSNotFound;
            glassOff  = [data rangeOfData:[feedprobe_markerGlassDisabled dataUsingEncoding:NSUTF8StringEncoding] options:0 range:all].location != NSNotFound;
            remoteOff = [data rangeOfData:[feedprobe_markerRemoteDisabled dataUsingEncoding:NSUTF8StringEncoding] options:0 range:all].location != NSNotFound;
        }
        if ([base rangeOfString:@"DYYY" options:NSCaseInsensitiveSearch].location != NSNotFound) hasDYYY = YES;
        if ([base rangeOfString:@"DySkin" options:NSCaseInsensitiveSearch].location != NSNotFound) hasDySkin = YES;
    }

    NSString *sjjVer = @"none";
    if (hasSJJ) {
        if (!poll6k)   sjjVer = @"baseline";      // 原版
        else if (!glassOff) sjjVer = @"L1";        // 仅轮询降频
        else if (!remoteOff) sjjVer = @"L2";       // +关玻璃
        else sjjVer = @"L3";                       // 省电版(全补丁)
    }

    // DYYY 低赞阈值（关键可疑配置）
    id lowLikes = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYFilterLowLikes"];
    id dyyyAutoPlay = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYEnableAutoPlay"];
    id dyyyAutoPlay2 = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYisEnableAutoPlay"];
    id sjjFilter = [[NSUserDefaults standardUserDefaults] objectForKey:@"sjj_recommend_page_filter_enabled_v2"];
    id sjjAutoPlay = [[NSUserDefaults standardUserDefaults] objectForKey:@"sjj_auto_play_feature_enabled_v1"];

    return @{
        @"hasSJJ": @(hasSJJ), @"hasDYYY": @(hasDYYY), @"hasDySkin": @(hasDySkin),
        @"sjjVer": sjjVer,
        @"DYYYFilterLowLikes": lowLikes ?: @"(unset)",
        @"DYYYEnableAutoPlay": dyyyAutoPlay ?: @"(unset)",
        @"DYYYisEnableAutoPlay": dyyyAutoPlay2 ?: @"(unset)",
        @"sjj_recommend_filter": sjjFilter ?: @"(unset)",
        @"sjj_auto_play": sjjAutoPlay ?: @"(unset)",
        @"dylibs": dylibs
    };
}

// ---- 判断是不是"主要滚动容器"（放宽：任何接近全屏的可滚动视图都记录）----
static BOOL feedprobe_isFeedScrollView(UIScrollView *sv) {
    if (!sv) return NO;
    CGFloat sh = [UIScreen mainScreen].bounds.size.height;
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    CGRect f = sv.frame;
    // 视图本身接近全屏（高>50%屏、宽>60%屏）
    if (f.size.height < sh * 0.5 || f.size.width < sw * 0.6) return NO;
    // 内容是可滚动的（超过视图高度），但不强制 1.5 倍——分页 feed 可能只多一点点
    if (sv.contentSize.height <= f.size.height + 10) return NO;
    return YES;
}

// 用视图在日志里带一个简化类名，方便定位哪个是真正的主 feed
static NSString *feedprobe_viewTag(UIView *v) {
    if (!v) return @"?";
    NSString *c = NSStringFromClass([v class]);
    if (c.length > 28) c = [c substringToIndex:28];
    return c;
}

@implementation FeedProbeMonitor

+ (void)feedprobe_start {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        feedprobe_logFile = feedprobe_logPath();
        feedprobe_session = [NSString stringWithFormat:@"%lld", fpnow()];

        // 会话快照
        NSDictionary *snap = feedprobe_snapshot();
        NSMutableString *snapJson = [NSMutableString string];
        [snapJson appendString:@"{"];
        NSUInteger idx = 0;
        for (NSString *k in snap) {
            if (idx++) [snapJson appendString:@","];
            id v = snap[k];
            if ([v isKindOfClass:[NSArray class]]) {
                NSMutableArray *qs = [NSMutableArray array];
                for (id e in (NSArray *)v) [qs addObject:fpj(e)];
                [snapJson appendFormat:@"%@:[%@]", fpj(k), [qs componentsJoinedByString:@","]];
            } else if ([v isKindOfClass:[NSNumber class]]) {
                [snapJson appendFormat:@"%@:%@", fpj(k), v];
            } else {
                [snapJson appendFormat:@"%@:%@", fpj(k), fpj(v)];
            }
        }
        [snapJson appendString:@"}"];
        feedprobe_appendLine([NSString stringWithFormat:
            @"{\"session\":\"%@\",\"event\":\"start\",\"ts\":%lld,\"snap\":%@}",
            feedprobe_session, fpnow(), snapJson]);

        // 定时心跳：每 2s 记录一次主 feed 的滚动状态（从已知 tag 找视图）
        feedprobe_queue = dispatch_queue_create("com.hzy.feedprobe.sampler", DISPATCH_QUEUE_SERIAL);
        feedprobe_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, feedprobe_queue);
        dispatch_source_set_timer(feedprobe_timer, DISPATCH_TIME_NOW,
                                  (uint64_t)(2.0 * NSEC_PER_SEC),
                                  (uint64_t)(0.5 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(feedprobe_timer, ^{
            @autoreleasepool {
                // 心跳主要给分析脚本对齐时间轴；不主动遍历视图层级（避免开销/崩溃）
                feedprobe_appendLine([NSString stringWithFormat:
                    @"{\"session\":\"%@\",\"event\":\"tick\",\"ts\":%lld}",
                    feedprobe_session, fpnow()]);
            }
        });
        dispatch_resume(feedprobe_timer);
    });
}

+ (void)feedprobe_noteScroll:(UIScrollView *)scrollView {
    if (!feedprobe_isFeedScrollView(scrollView)) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - feedprobe_lastScrollLog < 0.15) return;
    feedprobe_lastScrollLog = now;

    feedprobe_feedTag = (NSUInteger)scrollView;  // 记住指针，仅作标识
    CGFloat y = scrollView.contentOffset.y;
    CGFloat ch = scrollView.contentSize.height;
    CGFloat fh = scrollView.frame.size.height;
    CGFloat remain = ch - y - fh;   // 距底部剩余
    feedprobe_appendLine([NSString stringWithFormat:
        @"{\"session\":\"%@\",\"event\":\"scroll\",\"ts\":%lld,\"ptr\":%lu,\"cls\":%@,\"y\":%.0f,\"content_h\":%.0f,\"frame_h\":%.0f,\"remain\":%.0f,\"near\":%d}",
        feedprobe_session, fpnow(), (unsigned long)feedprobe_feedTag,
        fpj(feedprobe_viewTag(scrollView)), y, ch, fh, remain,
        remain < feedprobe_nearBottomPoints ? 1 : 0]);
}

+ (void)feedprobe_noteReload:(UIView *)view {
    if (!feedprobe_isFeedScrollView((UIScrollView *)view)) return;
    UIScrollView *sv = (UIScrollView *)view;
    feedprobe_appendLine([NSString stringWithFormat:
        @"{\"session\":\"%@\",\"event\":\"reload\",\"ts\":%lld,\"ptr\":%lu,\"cls\":%@,\"content_h\":%.0f}",
        feedprobe_session, fpnow(), (unsigned long)(NSUInteger)view,
        fpj(feedprobe_viewTag(view)), sv.contentSize.height]);
}

+ (void)feedprobe_noteInsert:(UIView *)view count:(NSUInteger)count {
    if (!feedprobe_isFeedScrollView((UIScrollView *)view)) return;
    UIScrollView *sv = (UIScrollView *)view;
    feedprobe_appendLine([NSString stringWithFormat:
        @"{\"session\":\"%@\",\"event\":\"insert\",\"ts\":%lld,\"ptr\":%lu,\"cls\":%@,\"n\":%lu,\"content_h\":%.0f}",
        feedprobe_session, fpnow(), (unsigned long)(NSUInteger)view,
        fpj(feedprobe_viewTag(view)), (unsigned long)count, sv.contentSize.height]);
}

+ (void)feedprobe_notePanGesture:(UIPanGestureRecognizer *)pan {
    if (!pan) return;
    CGPoint v = [pan velocityInView:pan.view];
    // 只记录明显的上滑动作（手指快速向上，contentOffset 会向下增大）
    if (v.y > -150) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - feedprobe_lastScrollLog < 0.1) return;
    feedprobe_lastScrollLog = now;
    feedprobe_appendLine([NSString stringWithFormat:
        @"{\"session\":\"%@\",\"event\":\"pan\",\"ts\":%lld,\"vy\":%.0f,\"cls\":%@}",
        feedprobe_session, fpnow(), v.y, fpj(feedprobe_viewTag(pan.view))]);
}

@end
