#import "PowerProbePaths.h"
#import "PowerProbeConfig.h"

NSString *powerprobe_logPath(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = paths.firstObject;
    if (!docs) return nil;
    NSString *dir = [docs stringByAppendingPathComponent:powerprobe_logDirName];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                          error:nil];
    return [dir stringByAppendingPathComponent:powerprobe_logFileName];
}
