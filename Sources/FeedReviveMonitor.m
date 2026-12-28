#import "FeedReviveMonitor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

// 在 FeedRevivePaths.m 中定义
NSString *feedrevive_logPath(void);

// ============================================================
// FeedRevive v47 —— 精准自愈版 + 首屏预拉（基于真机 scan.jsonl 与 revive.jsonl）
//
// v47 新增（相对 v46）：
//   v46 纯事件驱动，只在用户下滑产生滚动事件后才补拉，导致"打开抖音
//   第一个视频看几分钟、还没滑就无新视频"时不会提前备货。
//   v47 在主 feed reloadData 后延迟 1.5s 检查一次：若内容高度不足 1.2 屏
//   （即过滤后只剩 ≤1 条视频），主动调用一次 _loadMore 提前拉下一批。
//   单次 dispatch_after、无常驻定时器、冷启动最多预拉 3 次、间隔≥10s。
//
// 探测结论：
//   - 推荐流控制器 AWEFeedTableViewController 自带无参方法：
//       _loadMore        (argc=0)
//       beginLoadMore    (argc=0)
//     这两个才是真正的"加载下一页"入口。
//   - 上一版猜的 loadMoreListData 属于 PureModePageListViewModel，
//     不在推荐流对象图里，所以永远找不到 → 失败。
//
// 关键改进：
//   上次对象图为空，因为 dump 发生在 feed 刚 reload、视图未挂载时
//   (content_h=0、responder 链空)。本版改为：
//   * 在真正断流时（滑到底 + 数据 2.5s 不涨，此时视图已挂载）才扫描；
//   * 从 UIApplication.windows 的 rootViewController 出发遍历整棵
//     VC 树（child/presented/nav/tab + view.subviews + responder），
//     不再依赖可能为空的 responder 链。
//
// 找到 AWEFeedTableViewController 后优先调 _loadMore，
// 否则 beginLoadMore。全程无参调用、异常保护、限流。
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
static void fr_revive(NSInteger round, NSString *src) {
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
                                                @"name": e.name ?: @"?", @"reason": e.reason ?: @"?"});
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
}

// ---- 每个 feed 视图的状态 ----
@interface FRState : NSObject
@property (nonatomic, assign) CGFloat lastContentH;
@property (nonatomic, assign) NSTimeInterval bottomSince;
@property (nonatomic, assign) NSTimeInterval lastReviveTime;
@property (nonatomic, assign) NSInteger reviveCount;
@property (nonatomic, assign) BOOL preloadScheduled;
@property (nonatomic, assign) NSTimeInterval lastPreloadTime;
@end
@implementation FRState
@end

static const char *kFRStateKey = "fr_state";
static NSInteger fr_preloadCount = 0;   // 冷启动最多预拉 3 次，避免异常反复请求
static FRState *fr_stateFor(UIScrollView *sv) {
    FRState *st = objc_getAssociatedObject(sv, kFRStateKey);
    if (!st) {
        st = [FRState new];
        st.lastContentH = -1;
        objc_setAssociatedObject(sv, kFRStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

@implementation FeedReviveMonitor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fr_logFile = feedrevive_logPath();
        fr_session = [NSString stringWithFormat:@"%lld", frnow()];
        fr_log(@"start", @{@"build": @"47"});
    });
}

+ (void)noteReload:(UIView *)view {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    st.lastContentH = sv.contentSize.height;
    st.bottomSince = 0;
    st.reviveCount = 0;

    // ---- v47 首屏预拉 ----
    // reloadData 时 cell 尚未布局，contentSize 常为 0，故延迟 1.5s 再判断：
    // 若不足 1.2 屏（过滤后只剩 ≤1 条视频），主动补拉一次，无需等用户下滑。
    // 单次 dispatch_after，无常驻定时器；冷启动最多 3 次、间隔≥10s。
    if (!st.preloadScheduled && fr_preloadCount < 3) {
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (now - st.lastPreloadTime >= 10.0) {
            st.preloadScheduled = YES;
            __weak UIScrollView *weakSV = sv;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIScrollView *strongSV = weakSV;
                if (!strongSV || !strongSV.window) return;
                FRState *st2 = fr_stateFor(strongSV);
                st2.preloadScheduled = NO;
                CGFloat ch = strongSV.contentSize.height;
                CGFloat fh = strongSV.frame.size.height;
                if (ch > 0 && ch <= fh * 1.2) {
                    NSTimeInterval t2 = [[NSDate date] timeIntervalSince1970];
                    if (t2 - st2.lastPreloadTime < 10.0) return;
                    st2.lastPreloadTime = t2;
                    fr_preloadCount += 1;
                    fr_log(@"preload", @{@"content_h": @(ch), @"frame_h": @(fh)});
                    fr_revive(0, @"preload");
                }
            });
        }
    }
}

+ (void)noteInsert:(UIView *)view count:(NSUInteger)count {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    FRState *st = fr_stateFor(sv);
    CGFloat ch = sv.contentSize.height;
    if (fabs(ch - st.lastContentH) > 0.5) {
        if (st.reviveCount > 0) {
            fr_log(@"recovered", @{@"content_h": @(ch), @"after_rounds": @(st.reviveCount)});
        }
        st.lastContentH = ch;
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

    if (fabs(ch - st.lastContentH) > 0.5) {
        st.lastContentH = ch;
        st.bottomSince = 0;
        st.reviveCount = 0;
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
    // 断流：滑到底 + 数据 2.5s 不增长
    if (now - st.bottomSince < 2.5) return;
    if (now - st.lastReviveTime < 4.0) return;   // 间隔≥4s
    if (st.reviveCount >= 12) {
        static NSTimeInterval lastGiveup = 0;
        if (now - lastGiveup > 10) { lastGiveup = now; fr_log(@"giveup", @{@"content_h": @(ch)}); }
        return;
    }
    st.lastReviveTime = now;
    st.reviveCount += 1;
    fr_revive(st.reviveCount, @"stall");
}

@end
