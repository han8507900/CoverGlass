#import <Foundation/Foundation.h>

// 返回抖音沙盒 Documents/PowerProbe/sessions.jsonl 的绝对路径，并确保目录存在。
// 沙盒路径是真实系统路径，不经越狱前缀转换。
FOUNDATION_EXPORT NSString *powerprobe_logPath(void);
