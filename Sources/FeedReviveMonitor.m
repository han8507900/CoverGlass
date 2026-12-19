#import "FeedReviveMonitor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

// 在 FeedRevivePaths.m 中定义
NSString *feedrevive_logPath(void);

// ============================================================
// FeedRevive —— feed 断流自愈
// 抖音建议流被过滤吃空后，列表只剩 1~2 条，滑到底却不再请求下一页。
// 本 tweak 检测到"滑到底 + 数据量不再增长"后，用运行时反射找到
// 抖音自己的 loadMoreListData（无参方法）并调用，补拉下一页。
//
// 安全原则：
//  1) 只认主 feed 类名白名单，不碰评论/搜索等其它列表
//  2) 只调用无参 selector（performSelector），不构造任何 block 参数
//  3) 反射对象必须同时满足 respondsToSelector + 类名白名单关键词
//  4) 全程 @try/@catch；次数上限；间隔限流
//  5) 不 hook 任何抖音私有方法，只 hook 系统 UIScrollView
// ============================================================

static NSString *fr_logFile = nil;
static NSString *fr_session = nil;

// ---- 每个 feed 视图的状态（关联对象，避免全局字典持有视图）----
@interface FRState : NSObject
@property (nonatomic, assign) CGFloat lastContentH;
@property (nonatomic, assign) NSTimeInterval lastChangeTime;
@property (nonatomic, assign) NSTimeInterval bottomSince;
@property (nonatomic, assign) NSTimeInterval lastReviveTime;
@property (nonatomic, assign) NSInteger reviveCount;
@end
@implementation FRState
@end

static const char *kFRStateKey = "fr_state";

static FRState *fr_stateFor(UIScrollView *sv) {
    FRState *st = objc_getAssociatedObject(sv, kFRStateKey);
    if (!st) {
        st = [FRState new];
        st.lastContentH = -1;
        objc_setAssociatedObject(sv, kFRStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

static NSString *frj(id obj) {
    if (!obj) return @"null";
    NSString *s = [NSString stringWithFormat:@"%@", obj];
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    return [NSString stringWithFormat:@"\"%@\"", s];
}

static long long frnow(void) {
    return (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

void fr_append(NSString *line) {
    if (!fr_logFile) return;
    @try {
        FILE *f = fopen([fr_logFile fileSystemRepresentation], "a");
        if (!f) return;
        fprintf(f, "%s\n", [line UTF8String]);
        fclose(f);
    } @catch (__unused NSException *e) {}
}

static void fr_log(NSString *event, NSDictionary *fields) {
    NSMutableString *js = [NSMutableString string];
    [js appendFormat:@"{\"session\":\"%@\",\"event\":%@,\"ts\":%lld", fr_session ?: @"?", frj(event), frnow()];
    for (NSString *k in fields) {
        id v = fields[k];
        if ([v isKindOfClass:[NSNumber class]]) {
            [js appendFormat:@",%@:%@", frj(k), v];
        } else {
            [js appendFormat:@",%@:%@", frj(k), frj(v)];
        }
    }
    [js appendString:@"}"];
    fr_append(js);
}

// ---- 主 feed 白名单：日志证实这两个类是抖音推荐流滚动容器 ----
static BOOL fr_isMainFeed(UIScrollView *sv) {
    if (!sv) return NO;
    NSString *cls = NSStringFromClass([sv class]);
    BOOL nameOK = ([cls isEqualToString:@"AWEFeedTableView"] ||
                   [cls isEqualToString:@"CachalotCollectionView"] ||
                   [cls isEqualToString:@"AWEFeedCollectionView"]);
    if (!nameOK) return NO;
    // 仍需接近全屏高，排除嵌入式小列表
    CGFloat sh = [UIScreen mainScreen].bounds.size.height;
    if (sv.frame.size.height < sh * 0.5) return NO;
    return YES;
}

// ---- 从视图沿 responder 链找所属 UIViewController ----
static UIViewController *fr_viewControllerFor(UIView *view) {
    UIResponder *r = view.nextResponder;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
        r = r.nextResponder;
    }
    return nil;
}

// ---- 递归扫描一个对象及其属性，找可安全调用 loadMoreListData 的目标 ----
// 目标必须：respondsToSelector(loadMoreListData) 且 类名含 Feed/Paging/Recommend/Data/Manager/Source
static id fr_findLoadTarget(id root, NSMutableSet *visited, NSInteger depth) {
    if (!root || depth > 3) return nil;
    @try {
        if ([visited containsObject:root]) return nil;
        [visited addObject:root];

        NSString *cn = NSStringFromClass([root class]);
        SEL sel = NSSelectorFromString(@"loadMoreListData");
        if ([root respondsToSelector:sel]) {
            BOOL kw = ([cn rangeOfString:@"Feed" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [cn rangeOfString:@"Paging" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [cn rangeOfString:@"Recommend" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [cn rangeOfString:@"Manager" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [cn rangeOfString:@"Data" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [cn rangeOfString:@"Source" options:NSCaseInsensitiveSearch].location != NSNotFound);
            if (kw) return root;
        }

        // 扫描 ivar（含私有），用 object_getIvar 读取对象类型
        unsigned int n = 0;
        Ivar *ivars = class_copyIvarList([root class], &n);
        if (ivars) {
            for (unsigned int i = 0; i < n; i++) {
                const char *enc = ivar_getTypeEncoding(ivars[i]);
                if (!enc || enc[0] != '@') continue;   // 只处理对象类型 ivar
                Ivar iv = ivars[i];
                id child = nil;
                @try { child = object_getIvar(root, iv); } @catch (__unused NSException *e) { continue; }
                if (!child) continue;
                id hit = fr_findLoadTarget(child, visited, depth + 1);
                if (hit) { free(ivars); return hit; }
            }
            free(ivars);
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

// ---- 执行补拉：只调用无参方法，绝对不构造 block ----
static void fr_revive(UIScrollView *sv, FRState *st) {
    UIViewController *vc = fr_viewControllerFor(sv);
    id target = fr_findLoadTarget(vc, [NSMutableSet set], 0);
    if (!target) {
        // VC 上没找到，退而求其次扫 scrollView 本身及其 delegate/dataSource
        @try {
            id del = sv.delegate;
            if (del) target = fr_findLoadTarget(del, [NSMutableSet set], 0);
        } @catch (__unused NSException *e) {}
    }
    NSString *cls = target ? NSStringFromClass([target class]) : @"(none)";
    BOOL ok = NO;
    SEL sel = NSSelectorFromString(@"loadMoreListData");
    if (target && [target respondsToSelector:sel]) {
        @try {
            // 无参 void 方法：用 objc_msgSend 直接调用，既绕过 ARC 的
            // performSelector-leaks 警告，也避免构造任何参数。
            ((void (*)(id, SEL))objc_msgSend)(target, sel);
            ok = YES;
        } @catch (NSException *e) {
            fr_log(@"call_exception", @{@"name": e.name ?: @"?", @"reason": e.reason ?: @"?"});
        }
    }
    fr_log(@"revive", @{
        @"target_cls": cls,
        @"ok": @(ok),
        @"content_h": @(sv.contentSize.height),
        @"round": @(st.reviveCount)
    });
}

@implementation FeedReviveMonitor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fr_logFile = feedrevive_logPath();
        fr_session = [NSString stringWithFormat:@"%lld", frnow()];
        fr_log(@"start", @{@"build": @"1"});
    });
}

+ (void)noteReload:(UIView *)view {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    st.lastContentH = sv.contentSize.height;
    st.lastChangeTime = [[NSDate date] timeIntervalSince1970];
    st.bottomSince = 0;
    st.reviveCount = 0;
    fr_log(@"reload", @{@"content_h": @(sv.contentSize.height)});
}

+ (void)noteInsert:(UIView *)view count:(NSUInteger)count {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    CGFloat ch = sv.contentSize.height;
    if (fabs(ch - st.lastContentH) > 0.5) {
        // 有新数据进来 → 确认自愈成功，状态复位
        if (st.reviveCount > 0) {
            fr_log(@"recovered", @{@"content_h": @(ch), @"after_rounds": @(st.reviveCount)});
        }
        st.lastContentH = ch;
        st.lastChangeTime = [[NSDate date] timeIntervalSince1970];
        st.bottomSince = 0;
        st.reviveCount = 0;
    }
}

+ (void)noteScroll:(UIScrollView *)scrollView {
    if (!fr_isMainFeed(scrollView)) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    CGFloat ch = scrollView.contentSize.height;
    CGFloat fh = scrollView.frame.size.height;
    CGFloat remain = ch - scrollView.contentOffset.y - fh;
    FRState *st = fr_stateFor(scrollView);

    // 数据高度变了 → 视为正常加载中，复位
    if (fabs(ch - st.lastContentH) > 0.5) {
        st.lastContentH = ch;
        st.lastChangeTime = now;
        st.bottomSince = 0;
        st.reviveCount = 0;
        return;
    }

    // 未到底：清除"到底计时"
    if (remain > fh * 0.15 + 40) {
        st.bottomSince = 0;
        return;
    }

    // 滑到底部：开始计时
    if (st.bottomSince == 0) {
        st.bottomSince = now;
        return;
    }

    // 到底且数据 2.5 秒不增长 → 判定断流
    if (now - st.bottomSince < 2.5) return;
    // 距上次补拉至少 4 秒，避免密集请求
    if (now - st.lastReviveTime < 4.0) return;
    // 单次卡死最多补拉 12 次，防止死循环/浪费流量
    if (st.reviveCount >= 12) {
        fr_log(@"giveup", @{@"content_h": @(ch)});
        return;
    }

    st.lastReviveTime = now;
    st.reviveCount += 1;
    fr_revive(scrollView, st);
}

@end
