#import <Foundation/Foundation.h>

NSString *feedrevive_logPath(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = paths.firstObject;
    if (!docs) return nil;
    NSString *dir = [docs stringByAppendingPathComponent:@"FeedRevive"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                          error:nil];
    return [dir stringByAppendingPathComponent:@"revive.jsonl"];
}
