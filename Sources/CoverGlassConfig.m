#import "CoverGlassConfig.h"
#import "CoverGlassPreferences.h"

@interface CoverGlassConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
@end

static void coverglass_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    CoverGlassConfig *config = (__bridge CoverGlassConfig *)observer;
    dispatch_async(config.reloadQueue, ^{
        [config coverglass_reload];
    });
}

@implementation CoverGlassConfig

+ (instancetype)coverglass_shared {
    static CoverGlassConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.hzy.coverglass.preferences", DISPATCH_QUEUE_SERIAL);
        [self coverglass_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, coverglass_preferencesDidChange,
            (__bridge CFStringRef)CoverGlassPreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        dispatch_async(_reloadQueue, ^{ [self coverglass_reload]; });
    }
    return self;
}

- (void)coverglass_reload {
    self.snapshot = coverglass_readPreferences();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:CoverGlassPreferencesChanged object:self];
    });
}

- (id)coverglass_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (BOOL)coverglass_isEnabled {
    return [self coverglass_boolForKey:@"enabled" defaultValue:NO];
}

- (BOOL)coverglass_boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    id value = [self coverglass_valueForKey:key defaultValue:@(defaultValue)];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : defaultValue;
}

- (double)coverglass_doubleForKey:(NSString *)key defaultValue:(double)defaultValue {
    id value = [self coverglass_valueForKey:key defaultValue:@(defaultValue)];
    if (![value isKindOfClass:[NSNumber class]]) return defaultValue;
    double result = [value doubleValue];
    return isfinite(result) ? result : defaultValue;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
