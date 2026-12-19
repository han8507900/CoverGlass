#import "FeedReviveMonitor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

// 在 FeedRevivePaths.m 中定义
NSString *feedrevive_logPath(void);
NSString *feedrevive_scanPath(void);

// ============================================================
// FeedRevive v45 —— 运行时探测版（只记录，不改行为）
// 上一版靠静态猜 loadMoreListData，真机证明反射目标选错。
// 本版不再调用任何抖音方法，而是把运行时真实存在的：
//   1) 所有类名含 Feed/Paging/Recommend/Manager 的类
//      里"加载更多/翻页/刷新"相关方法的完整 selector 和参数个数
//   2) 从主 feed 视图沿 responder 链 + ivar 图能摸到的对象
//      及其响应的候选 selector
// 全部写到 scan.jsonl。拿到这份地图后再精准补拉。
// 全程只读反射，不 hook 抖音私有方法，不改变任何行为。
// ============================================================

static NSString *fr_logFile = nil;
static NSString *fr_scanFile = nil;
static NSString *fr_session = nil;
static __weak UIScrollView *g_mainFeed = nil;
static NSArray *g_candSels = nil;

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

// revive.jsonl：保留事件（断流检测），不补拉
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
    fr_appendTo(fr_logFile, js);
}

// scan.jsonl：探测地图，用 NSJSONSerialization 保证合法 JSON（含数组/字典）
static void fr_scanLog(NSString *event, NSDictionary *fields) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:fields];
    d[@"event"] = event;
    d[@"session"] = fr_session ?: @"?";
    d[@"ts"] = @(frnow());
    NSData *jd = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (!jd) return;
    NSString *line = [[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding];
    fr_appendTo(fr_scanFile, line);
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

// ---- 关键词 ----
static BOOL fr_classInteresting(NSString *cn) {
    NSArray *kw = @[@"Feed", @"Paging", @"Recommend", @"Manager", @"DataSource",
                    @"Source", @"Loader", @"Request", @"Service", @"Controller", @"List"];
    for (NSString *k in kw) {
        if ([cn rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static BOOL fr_selInteresting(NSString *sn) {
    NSArray *kw = @[@"loadmore", @"loadnext", @"nextpage", @"pullmore", @"fetchmore",
                    @"requestmore", @"moredata", @"loaddata", @"refreshfeed", @"getmore",
                    @"appenddata", @"recommendlist", @"loadinitial", @"loadinitialdata",
                    @"requestfeed", @"fetchfeed", @"paging"];
    NSString *low = [sn lowercaseString];
    for (NSString *k in kw) {
        if ([low rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static UIViewController *fr_vcFor(UIView *view) {
    UIResponder *r = view.nextResponder;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
        r = r.nextResponder;
    }
    return nil;
}

// ---- 1) 枚举所有已加载类，dump 候选方法 + 单例入口 ----
static void fr_dumpAllClasses(void) {
    unsigned int n = 0;
    Class *classes = objc_copyClassList(&n);
    NSMutableArray *candSels = [NSMutableArray array];
    unsigned int interestingClasses = 0;

    for (unsigned int i = 0; i < n; i++) {
        Class c = classes[i];
        NSString *cn = NSStringFromClass(c);
        if (!fr_classInteresting(cn)) continue;

        NSMutableArray *methods = [NSMutableArray array];
        unsigned int mn = 0;
        Method *ml = class_copyMethodList(c, &mn);
        for (unsigned int j = 0; j < mn; j++) {
            NSString *sn = NSStringFromSelector(method_getName(ml[j]));
            if (!fr_selInteresting(sn)) continue;
            int argc = method_getNumberOfArguments(ml[j]) - 2; // 去掉 self / _cmd
            [methods addObject:@{@"sel": sn, @"argc": @(argc)}];
            if (![candSels containsObject:sn]) [candSels addObject:sn];
        }
        if (ml) free(ml);

        // 单例/共享实例入口（可能存在 manager 单例）
        NSMutableArray *singles = [NSMutableArray array];
        for (NSString *ss in @[@"sharedInstance", @"sharedManager", @"shared", @"instance", @"defaultManager", @"shareInstance"]) {
            SEL s = NSSelectorFromString(ss);
            if (class_respondsToSelector(c, s)) [singles addObject:ss];
        }

        if (methods.count || singles.count) {
            interestingClasses++;
            fr_scanLog(@"class", @{@"cls": cn,
                                   @"methods": methods,
                                   @"singles": singles});
        }
    }
    if (classes) free(classes);

    g_candSels = candSels;
    fr_scanLog(@"class_done", @{@"total_classes": @(n),
                                @"interesting": @(interestingClasses),
                                @"candidate_selectors": @(candSels.count)});
}

// ---- 2) 递归扫对象图，记录命中候选 selector 的对象 ----
static void fr_scanObj(id obj, NSMutableSet *visited, int depth, NSMutableArray *out) {
    if (!obj || depth > 5 || [visited containsObject:obj] || out.count >= 80) return;
    [visited addObject:obj];
    @try {
        NSMutableArray *hits = [NSMutableArray array];
        for (NSString *sn in g_candSels) {
            if ([obj respondsToSelector:NSSelectorFromString(sn)]) [hits addObject:sn];
        }
        if (hits.count) {
            [out addObject:@{@"cls": NSStringFromClass([obj class]),
                             @"depth": @(depth),
                             @"selectors": hits}];
        }
        unsigned int n = 0;
        Ivar *ivs = class_copyIvarList([obj class], &n);
        if (ivs) {
            for (unsigned int i = 0; i < n; i++) {
                const char *enc = ivar_getTypeEncoding(ivs[i]);
                if (!enc || enc[0] != '@') continue; // 只扫对象类型 ivar
                id child = nil;
                @try { child = object_getIvar(obj, ivs[i]); } @catch (__unused NSException *e) { continue; }
                if (child) fr_scanObj(child, visited, depth + 1, out);
            }
            free(ivs);
        }
    } @catch (__unused NSException *e) {}
}

static void fr_dumpObjectGraph(UIScrollView *sv) {
    @try {
        NSString *svCls = NSStringFromClass([sv class]);
        fr_scanLog(@"feed_view", @{@"cls": svCls,
                                   @"content_h": @(sv.contentSize.height)});

        // responder 链
        NSMutableArray *chain = [NSMutableArray array];
        UIResponder *r = sv.nextResponder;
        while (r && chain.count < 14) {
            [chain addObject:NSStringFromClass([r class])];
            r = r.nextResponder;
        }
        fr_scanLog(@"responder_chain", @{@"chain": chain});

        UIViewController *vc = fr_vcFor(sv);
        fr_scanLog(@"vc", @{@"cls": vc ? NSStringFromClass([vc class]) : @"(none)"});

        NSMutableSet *visited = [NSMutableSet set];
        NSMutableArray *hits = [NSMutableArray array];
        fr_scanObj(vc, visited, 0, hits);

        // delegate / dataSource
        @try {
            id del = sv.delegate;
            if (del) {
                fr_scanLog(@"delegate", @{@"cls": NSStringFromClass([del class])});
                fr_scanObj(del, visited, 0, hits);
            }
        } @catch (__unused NSException *e) {}

        fr_scanLog(@"object_graph", @{@"hits": hits});
    } @catch (__unused NSException *e) {}
}

// ---- 一次性 dump（首次检测到主 feed 时触发，正好在卡住前拿到完整地图）----
static void fr_dumpOnce(UIScrollView *sv) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fr_scanLog(@"dump_begin", @{});
        fr_dumpAllClasses();
        if (sv) fr_dumpObjectGraph(sv);
        fr_scanLog(@"dump_end", @{});
    });
}

// ---- 每个 feed 视图的轻量状态（只用于断流检测记录，不补拉）----
@interface FRState : NSObject
@property (nonatomic, assign) CGFloat lastContentH;
@property (nonatomic, assign) NSTimeInterval bottomSince;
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

@implementation FeedReviveMonitor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fr_logFile = feedrevive_logPath();
        fr_scanFile = feedrevive_scanPath();
        fr_session = [NSString stringWithFormat:@"%lld", frnow()];
        fr_log(@"start", @{@"build": @"45-probe"});
        fr_scanLog(@"start", @{@"build": @"45-probe"});
    });
}

+ (void)noteReload:(UIView *)view {
    if (![view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)view;
    if (!fr_isMainFeed(sv)) return;
    g_mainFeed = sv;
    fr_dumpOnce(sv);
    FRState *st = fr_stateFor(sv);
    st.lastContentH = sv.contentSize.height;
    st.bottomSince = 0;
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
    g_mainFeed = scrollView;
    fr_dumpOnce(scrollView);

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
        fr_log(@"bottom_hit", @{@"content_h": @(ch)});
        return;
    }
    if (now - st.bottomSince >= 2.5) {
        // 只记录断流，不补拉
        static NSTimeInterval lastStallLog = 0;
        if (now - lastStallLog > 5) {
            lastStallLog = now;
            fr_log(@"stall_detected", @{@"content_h": @(ch)});
        }
    }
}

@end
