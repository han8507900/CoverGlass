#import "PowerProbeConfig.h"

NSTimeInterval const powerprobe_sampleInterval = 3.0;
NSString * const powerprobe_logDirName  = @"PowerProbe";
NSString * const powerprobe_logFileName = @"sessions.jsonl";

NSString * const powerprobe_markerPoll            = @"setInterval(scan,";
NSString * const powerprobe_markerPollPatched     = @"setInterval(scan,6000)";
NSString * const powerprobe_markerGlassDisabled   = @"sjj_ios26_glass_scope_comment_disable_v1";
NSString * const powerprobe_markerRemoteDisabled  = @"sjj_remote_beta_urX";
