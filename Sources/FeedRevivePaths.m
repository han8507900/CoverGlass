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

// 探测版日志：运行时对象图/方法清单
NSString *feedrevive_scanPath(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = paths.firstObject;
    if (!docs) return nil;
    NSString *dir = [docs stringByAppendingPathComponent:@"FeedRevive"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                          error:nil];
    return [dir stringByAppendingPathComponent:@"scan.jsonl"];
}
