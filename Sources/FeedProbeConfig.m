#import "FeedProbeConfig.h"

NSString * const feedprobe_logDirName  = @"FeedProbe";
NSString * const feedprobe_logFileName = @"feed.jsonl";

NSString * const feedprobe_markerSJJ            = @"setInterval(scan,";
NSString * const feedprobe_markerPollPatched    = @"setInterval(scan,6000)";
NSString * const feedprobe_markerGlassDisabled  = @"sjj_ios26_glass_scope_comment_disable_v1";
NSString * const feedprobe_markerRemoteDisabled = @"sjj_remote_beta_urX";

NSTimeInterval const feedprobe_pageWatchTimeout = 3.0;
CGFloat const feedprobe_nearBottomPoints = 1200.0;
