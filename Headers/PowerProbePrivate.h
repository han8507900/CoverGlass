#import <Foundation/Foundation.h>

// 版本识别：遍历已加载 dylib 的特征串，返回 baseline / L1 / L2 / L3 / unknown。
FOUNDATION_EXPORT NSString *powerprobe_detectVersion(void);

// 追加一行 JSONL 到日志文件。
FOUNDATION_EXPORT void powerprobe_appendLine(NSString *line);
