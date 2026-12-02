#import "PowerProbeMonitor.h"
#import "PowerProbePrivate.h"
#import "PowerProbeConfig.h"
#import "PowerProbePaths.h"
#import <mach/mach.h>
#import <mach/task_info.h>
#import <mach-o/dyld.h>
#import <UIKit/UIKit.h>
#import <stdatomic.h>

static atomic_int powerprobe_foreground = 1;
static NSString *powerprobe_sessionId   = nil;
static NSString *powerprobe_version     = @"unknown";
static NSString *powerprobe_logFile     = nil;
static uint64_t  powerprobe_lastUser    = 0;
static uint64_t  powerprobe_lastSystem  = 0;
static BOOL      powerprobe_hasLast     = NO;

// ARC 下 dispatch_source 必须被强引用持有，否则 block 结束后 timer 被释放，
// 采样只触发一次就停止。用 static 全局持有确保整个进程生命周期有效。
static dispatch_source_t powerprobe_timer = nil;
static dispatch_queue_t  powerprobe_queue = nil;

// 版本识别诊断计数
static NSUInteger powerprobe_scannedDylibs = 0;
static BOOL       powerprobe_markerFound   = NO;

NSString *powerprobe_detectVersion(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *cname = _dyld_get_image_name(i);
        if (!cname) continue;
        NSString *path = [NSString stringWithUTF8String:cname];
        // roothide 隐根下 dylib 路径可能不含 "DynamicLibraries"，只按扩展名筛选
        if ([path rangeOfString:@".dylib"].location == NSNotFound) continue;

        NSData *data = [NSData dataWithContentsOfFile:path];
        if (!data || data.length < 100) continue;
        powerprobe_scannedDylibs++;
        NSRange all = NSMakeRange(0, data.length);
        if ([data rangeOfData:[powerprobe_markerPoll dataUsingEncoding:NSUTF8StringEncoding]
                      options:0 range:all].location == NSNotFound) {
            continue;  // 不是抖音优化 dylib
        }
        powerprobe_markerFound = YES;

        BOOL poll6k = [data rangeOfData:[powerprobe_markerPollPatched dataUsingEncoding:NSUTF8StringEncoding]
                                options:0 range:all].location != NSNotFound;
        BOOL glassOff = [data rangeOfData:[powerprobe_markerGlassDisabled dataUsingEncoding:NSUTF8StringEncoding]
                                  options:0 range:all].location != NSNotFound;
        BOOL remoteOff = [data rangeOfData:[powerprobe_markerRemoteDisabled dataUsingEncoding:NSUTF8StringEncoding]
                                   options:0 range:all].location != NSNotFound;

        if (!poll6k)   return @"baseline";
        if (!glassOff) return @"L1";
        if (!remoteOff) return @"L2";
        return @"L3";
    }
    return @"unknown";
}

void powerprobe_appendLine(NSString *line) {
    if (!powerprobe_logFile) return;
    FILE *f = fopen([powerprobe_logFile fileSystemRepresentation], "a");
    if (!f) return;
    fprintf(f, "%s\n", [line UTF8String]);
    fclose(f);
}

static void powerprobe_sample(void) {
    // 双来源取 CPU 时间：现代 iOS 上 TASK_BASIC_INFO 的 user_time/system_time
    // 可能恒为 0（内核把统计移到线程级），故优先用 TASK_THREAD_TIMES_INFO，
    // 再取两者较大值兜底。RSS 仍从 TASK_BASIC_INFO 读（该字段可靠）。
    uint64_t userUS = 0, sysUS = 0;
    double rssMB = 0;

    struct task_thread_times_info tti;
    mach_msg_type_number_t c1 = TASK_THREAD_TIMES_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_THREAD_TIMES_INFO, (task_info_t)&tti, &c1) == KERN_SUCCESS) {
        userUS = (uint64_t)tti.user_time.seconds * 1000000ULL + (uint64_t)tti.user_time.microseconds;
        sysUS  = (uint64_t)tti.system_time.seconds * 1000000ULL + (uint64_t)tti.system_time.microseconds;
    }

    struct task_basic_info bi;
    mach_msg_type_number_t c2 = TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_BASIC_INFO, (task_info_t)&bi, &c2) == KERN_SUCCESS) {
        rssMB = (double)bi.resident_size / (1024.0 * 1024.0);
        uint64_t u2 = (uint64_t)bi.user_time.seconds * 1000000ULL + (uint64_t)bi.user_time.microseconds;
        uint64_t s2 = (uint64_t)bi.system_time.seconds * 1000000ULL + (uint64_t)bi.system_time.microseconds;
        if (u2 + s2 > userUS + sysUS) { userUS = u2; sysUS = s2; }
    }
    if (userUS + sysUS == 0) return;

    uint64_t deltaUS = 0;
    if (powerprobe_hasLast && userUS >= powerprobe_lastUser && sysUS >= powerprobe_lastSystem) {
        deltaUS = (userUS - powerprobe_lastUser) + (sysUS - powerprobe_lastSystem);
    }
    powerprobe_lastUser = userUS;
    powerprobe_lastSystem = sysUS;
    powerprobe_hasLast = YES;

    long long tsms = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    int fg = atomic_load(&powerprobe_foreground);

    NSString *line = [NSString stringWithFormat:
        @"{\"session\":\"%@\",\"version\":\"%@\",\"ts\":%lld,\"fg\":%d,\"cpu_ms\":%llu,\"user_us\":%llu,\"sys_us\":%llu,\"rss_mb\":%.2f}",
        powerprobe_sessionId, powerprobe_version, tsms, fg,
        (unsigned long long)(deltaUS / 1000ULL),
        (unsigned long long)userUS, (unsigned long long)sysUS, rssMB];
    powerprobe_appendLine(line);
}

@implementation PowerProbeMonitor

+ (void)powerprobe_start {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        powerprobe_logFile = powerprobe_logPath();
        powerprobe_version = powerprobe_detectVersion();

        long long tsms = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
        powerprobe_sessionId = [NSString stringWithFormat:@"%lld-%@", tsms, powerprobe_version];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
                atomic_store(&powerprobe_foreground, 1);
            }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
                atomic_store(&powerprobe_foreground, 0);
            }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
                atomic_store(&powerprobe_foreground, 0);
            }];

        NSString *start = [NSString stringWithFormat:
            @"{\"session\":\"%@\",\"event\":\"start\",\"version\":\"%@\",\"ts\":%lld,\"scanned\":%lu,\"marker\":%d}",
            powerprobe_sessionId, powerprobe_version, tsms,
            (unsigned long)powerprobe_scannedDylibs, powerprobe_markerFound ? 1 : 0];
        powerprobe_appendLine(start);
        NSLog(@"[PowerProbe] session=%@ version=%@ scanned=%lu marker=%d log=%@",
              powerprobe_sessionId, powerprobe_version,
              (unsigned long)powerprobe_scannedDylibs, powerprobe_markerFound ? 1 : 0,
              powerprobe_logFile);

        powerprobe_queue = dispatch_queue_create("com.hzy.powerprobe.sampler", DISPATCH_QUEUE_SERIAL);
        powerprobe_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, powerprobe_queue);
        dispatch_source_set_timer(powerprobe_timer, DISPATCH_TIME_NOW,
            (uint64_t)(powerprobe_sampleInterval * NSEC_PER_SEC),
            (uint64_t)(0.5 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(powerprobe_timer, ^{
            @autoreleasepool { powerprobe_sample(); }
        });
        dispatch_resume(powerprobe_timer);
    });
}

@end
