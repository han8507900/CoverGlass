#import "FeedProbePaths.h"
#import "FeedProbeConfig.h"

NSString *feedprobe_logPath(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = paths.firstObject;
    if (!docs) return nil;
    NSString *dir = [docs stringByAppendingPathComponent:feedprobe_logDirName];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                          error:nil];
    return [dir stringByAppendingPathComponent:feedprobe_logFileName];
}
