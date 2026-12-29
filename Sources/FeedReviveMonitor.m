#import "FeedReviveMonitor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

// 在 FeedRevivePaths.m 中定义
NSString *feedrevive_logPath(void);

// ============================================================
// FeedRevive v48 —— 低库存持续补货版（基于真机 scan.jsonl / revive.jsonl）
//
// 为什么还要改：
//   DYYY 10000 赞过滤 + 推荐池长尾化，使一批 feed 被过滤到 0~1 条
//   的概率越来越高。v47 只在"滑到底 + 等到补一次"时行动，
//   目标 1.2 屏、只补 1 次、间隔 4s，用户体感是"每次要等很久"。
//
// v48 改为"补货链"：
//   * 库存目标 2 屏（约 2 条可看视频）
//   * 主 feed reload 后 0.8s 复查；滑到底 0.5s 无变化立即复查
//   * 不足 2 屏就每 1.3s 调一次 _loadMore，直到够 2 屏或本轮满 18 次
//   * 满 18 次仍不足 → 记 giveup，冷却 8s；用户再下滑可开启新一轮
//   * 全程 dispatch_after 链式单发，无常驻定时器；退后台/离开页面自动停
//   * 只调真机确认过的无参 _loadMore / beginLoadMore，异常保护
// ============================================================

static NSString *fr_logFile = nil;
static NSString *fr_session = nil;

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

static void fr_appendTo(NSString *file, NSString *line) {
    if (!file) return;
    @try {
        FILE *f = fopen([file fileSystemRepresentation], "a");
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
        } else if ([v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSDictionary class]]) {
            NSData *jd = [NSJSONSerialization dataWithJSONObject:v options:0 error:nil];
            NSString *jstr = jd ? [[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding] : @"null";
            [js appendFormat:@",%@:%@", frj(k), jstr];
        } else {
            [js appendFormat:@",%@:%@", frj(k), frj(v)];
        }
    }
    [js appendString:@"}"];
    fr_appendTo(fr_logFile, js);
}

// ---- 主 feed 白名单 ----
static BOOL fr_isMainFeed(UIScrollView *sv) {
    if (!sv) return NO;
    NSString *cls = NSStringFromClass([sv class]);
    BOOL nameOK = ([cls isEqualToString:@"AWEFeedTableView"] ||
                   [cls isEqualToString:@"CachalotCollectionView"] ||
                   [cls isEqualToString:@"AWEFeedCollectionView"]);
    if (!nameOK) return NO;
    CGFloat sh = [UIScreen mainScreen].bounds.size.height;
    if (sv.frame.size.height < sh * 0.5) return NO;
    return YES;
}

static BOOL fr_isTargetVC(NSString *cn) {
    return ([cn isEqualToString:@"AWEFeedTableViewController"] ||
            [cn isEqualToString:@"AWEFeedControllerManager"]);
}

// ---- 递归扫描一个 VC（静态 C 函数，避免 block 递归的 ARC 警告）----
static void fr_scanVC(UIViewController *vc, int depth, NSMutableArray *found, NSMutableSet *visited) {
    if (!vc || depth > 8 || [visited containsObject:vc]) return;
    [visited addObject:vc];
    if (fr_isTargetVC(NSStringFromClass([vc class]))) {
        if (![found containsObject:vc]) [found addObject:vc];
    }
    for (UIViewController *c in vc.childViewControllers) fr_scanVC(c, depth + 1, found, visited);
    if (vc.presentedViewController) fr_scanVC(vc.presentedViewController, depth + 1, found, visited);
    if ([vc isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *c in ((UINavigationController *)vc).viewControllers) fr_scanVC(c, depth + 1, found, visited);
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *c in ((UITabBarController *)vc).viewControllers) fr_scanVC(c, depth + 1, found, visited);
    }
    // 从 view 层级里的 feed 视图沿 responder 找控制器
    @try {
        if (vc.isViewLoaded) {
            NSMutableArray *stack = [NSMutableArray arrayWithObject:vc.view];
            int guard = 0;
            while (stack.count && guard++ < 400) {
                UIView *v = stack.lastObject;
                [stack removeLastObject];
                NSString *vcn = NSStringFromClass([v class]);
                if ([vcn isEqualToString:@"AWEFeedTableView"] ||
                    [vcn isEqualToString:@"CachalotCollectionView"] ||
                    [vcn isEqualToString:@"AWEFeedCollectionView"]) {
                    UIResponder *r = v.nextResponder;
                    while (r) {
                        if (fr_isTargetVC(NSStringFromClass([r class]))) {
                            if (![found containsObject:r]) [found addObject:(id)r];
                            break;
                        }
                        r = r.nextResponder;
                    }
                }
                [stack addObjectsFromArray:v.subviews];
            }
        }
    } @catch (__unused NSException *e) {}
}

// ---- 从 window 根节点遍历整棵对象树，找推荐流控制器 ----
static NSMutableArray *fr_collectCandidates(void) {
    NSMutableArray *found = [NSMutableArray array];
    NSMutableSet *visited = [NSMutableSet set];
    @try {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            fr_scanVC(w.rootViewController, 0, found, visited);
        }
    } @catch (__unused NSException *e) {}
    return found;
}

// ---- 执行补拉：只调无参方法，全程保护 ----
static BOOL fr_revive(NSInteger round, NSString *src) {
    NSArray *targets = fr_collectCandidates();
    NSMutableArray *classes = [NSMutableArray array];
    for (id t in targets) [classes addObject:NSStringFromClass([t class])];
    fr_log(@"scan", @{@"n": @(targets.count), @"classes": classes});

    BOOL ok = NO;
    NSString *called = @"(none)";
    NSString *targetCls = @"(none)";

    for (id t in targets) {
        NSString *cn = NSStringFromClass([t class]);
        targetCls = cn;
        // 优先 _loadMore，其次 beginLoadMore（都是 argc=0 无参）
        SEL sels[2] = { NSSelectorFromString(@"_loadMore"), NSSelectorFromString(@"beginLoadMore") };
        for (int i = 0; i < 2; i++) {
            SEL s = sels[i];
            if ([t respondsToSelector:s]) {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(t, s);
                    ok = YES;
                    called = NSStringFromSelector(s);
                    break;
                } @catch (NSException *e) {
                    fr_log(@"call_exception", @{@"sel": NSStringFromSelector(s),
                                                @"name": e.name ?: @"?",
                                                @"reason": e.reason ?: @"?"});
                }
            }
        }
        if (ok) break;
    }

    fr_log(@"revive", @{@"ok": @(ok),
                        @"target_cls": targetCls,
                        @"called": called,
                        @"round": @(round),
                        @"src": src ?: @"stall"});
    return ok;
}

// ---- 每个 feed 视图的状态 ----
@interface FRState : NSObject
@property (nonatomic, assign) CGFloat lastContentH;
@property (nonatomic, assign) NSTimeInterval bottomSince;
@property (nonatomic, assign) NSTimeInterval lastReviveTime;
@property (nonatomic, assign) NSTimeInterval lastGiveupTime;
@property (nonatomic, assign) NSInteger reviveCount;
@property (nonatomic, assign) BOOL probeScheduled;
@property (nonatomic, assign) NSInteger emptyWaits;
@end
@implementation FRState
@end

static const char *kFRStateKey = "fr_state";

// 库存目标：2 屏（约 2 条可看视频）
static const CGFloat FR_BUFFER_SCREENS = 2.0;
// 单轮最多补拉次数（约 18 × 1.3s ≈ 24 秒）
static const NSInteger FR_MAX_ROUNDS = 18;
// 补拉间隔（秒）
static const NSTimeInterval FR_STEP_INTERVAL = 1.3;
// 达标（≥2 屏）后停止补拉

static FRState *fr_stateFor(UIScrollView *sv) {
    FRState *st = objc_getAssociatedObject(sv, kFRStateKey);
    if (!st) {
        st = [FRState new];
        st.lastContentH = -1;
        objc_setAssociatedObject(sv, kFRStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

static void fr_bufferStep(UIScrollView *sv, NSString *src);

// 安排一次检查（去重，单发，无常驻定时器）
static void fr_scheduleProbe(UIScrollView *sv, NSTimeInterval delay, NSString *src) {
    if (!sv) return;
    FRState *st = fr_stateFor(sv);
    if (st.probeScheduled) return;
    st.probeScheduled = YES;
    __weak UIScrollView *wsv = sv;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIScrollView *s2 = wsv;
        if (!s2) return;
        FRState *st2 = fr_stateFor(s2);
        st2.probeScheduled = NO;
        fr_bufferStep(s2, src);
    });
}

// ---- 补货链核心 ----
// 库存 < 2 屏 → 补拉一次并继续排下一次检查；够 2 屏 / 满 18 次 / 退后台 → 停
static void fr_bufferStep(UIScrollView *sv, NSString *src) {
    if (!sv) return;
    if (!sv.window) return;                     // 不在前台（退后台/已离开）直接停
    FRState *st = fr_stateFor(sv);
    CGFloat fh = sv.frame.size.height;
    CGFloat ch = sv.contentSize.height;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

    if (ch <= 0) {
        // reload 后 cell 可能还没布局完，空等最多 2 次再决定
        if (st.emptyWaits < 2) {
            st.emptyWaits += 1;
            fr_scheduleProbe(sv, 0.8, src);
            return;
        }
    } else {
        st.emptyWaits = 0;
    }

    if (ch >= fh * FR_BUFFER_SCREENS) {
        // 库存够了，收手
        if (st.reviveCount > 0) {
            fr_log(@"recovered", @{@"content_h": @(ch), @"after_rounds": @(st.reviveCount)});
        }
        st.reviveCount = 0;
        return;
    }

    if (now - st.lastReviveTime < 1.0) return;  // 硬间隔，防止请求过密

    if (st.reviveCount >= FR_MAX_ROUNDS) {
        if (now - st.lastGiveupTime > 8.0) {
            st.lastGiveupTime = now;
            fr_log(@"giveup", @{@"content_h": @(ch), @"rounds": @(st.reviveCount)});
        }
        return;
    }

    st.lastReviveTime = now;
    st.reviveCount += 1;
    BOOL ok = fr_revive(st.reviveCount, src);
    if (!ok) {
        // 找不到目标（异常情况）不继续链式轰炸
        return;
    }
    fr_scheduleProbe(sv, FR_STEP_INTERVAL, src);
}

@implementation FeedReviveMonitor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fr_logFile = feedrevive_logPath();
        fr_session = [NSString stringWithFormat:@"%lld", frnow()];
        fr_log(@"start", @{@"build": @"48"});
    });
}

+ (void)noteReload:(UIView *)view {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    CGFloat ch = sv.contentSize.height;

    // 不在这里重置 reviveCount：补拉返回的数据常走 reloadData，
    // 若按时长重置会在慢请求时变成无限补拉。计数只由
    // "库存达标" 或 "用户再次下滑 + 冷却结束" 重置。
    st.emptyWaits = 0;
    st.bottomSince = 0;
    st.lastContentH = ch;

    // reload 后 cell 尚未布局(content_h 可能为 0)，0.8s 后复查库存
    fr_scheduleProbe(sv, 0.8, @"reload");
}

+ (void)noteInsert:(UIView *)view count:(NSUInteger)count {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    CGFloat ch = sv.contentSize.height;
    if (fabs(ch - st.lastContentH) > 0.5) {
        st.lastContentH = ch;
        st.bottomSince = 0;
    }
}

+ (void)noteScroll:(UIScrollView *)scrollView {
    if (!fr_isMainFeed(scrollView)) return;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    CGFloat ch = scrollView.contentSize.height;
    CGFloat fh = scrollView.frame.size.height;
    CGFloat remain = ch - scrollView.contentOffset.y - fh;
    FRState *st = fr_stateFor(scrollView);

    if (fabs(ch - st.lastContentH) > 0.5) {
        st.lastContentH = ch;
        st.bottomSince = 0;
        return;
    }
    if (remain > fh * 0.15 + 40) {
        st.bottomSince = 0;
        return;
    }
    if (st.bottomSince == 0) {
        st.bottomSince = now;
        return;
    }

    // 滑到底后 0.5 秒数据没变 → 立即启动/恢复补货链（不等 v47 的 2.5 秒）
    if (now - st.bottomSince < 0.5) return;
    if (st.probeScheduled) return;
    if (st.reviveCount >= FR_MAX_ROUNDS) {
        if (now - st.lastGiveupTime < 8.0) return;   // giveup 后冷却 8 秒
        st.reviveCount = 0;                          // 用户再次下滑 → 开新一轮
    }
    fr_scheduleProbe(scrollView, 0.3, @"stall");
}

@end
