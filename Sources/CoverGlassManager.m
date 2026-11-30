#import "CoverGlassManager.h"
#import "CoverGlassConfig.h"
#import "CoverGlassGlassView.h"
#import "CoverGlassPreferences.h"
#import <objc/runtime.h>

NSString * const CoverGlassRoleControlCenter = @"controlCenter";
NSString * const CoverGlassRoleNotificationCenter = @"notificationCenter";

// Tag base chosen to avoid collisions with system subview tags.
static NSInteger const CoverGlassViewTag = 0x474C4153; // "GLAS"

@interface CoverGlassManager ()
@property (nonatomic, strong) NSHashTable *coverglass_hostViews;
@end

@implementation CoverGlassManager

+ (instancetype)coverglass_shared {
    static CoverGlassManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _coverglass_hostViews = [NSHashTable weakObjectsHashTable];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(coverglass_preferencesChanged:)
            name:CoverGlassPreferencesChanged
            object:nil];
    }
    return self;
}

- (void)coverglass_preferencesChanged:(NSNotification *)note {
    // Config reload already happened on the serial queue; refresh UI on main.
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *host in [self.coverglass_hostViews allObjects]) {
            NSString *role = [self coverglass_roleForHostView:host] ?: CoverGlassRoleControlCenter;
            [self coverglass_applyGlassToView:host role:role];
        }
    });
}

- (void)coverglass_setRole:(NSString *)role forHostView:(UIView *)host {
    objc_setAssociatedObject(host, @selector(coverglass_roleForHostView:), role,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

- (NSString *)coverglass_roleForHostView:(UIView *)host {
    return objc_getAssociatedObject(host, @selector(coverglass_roleForHostView:));
}

- (BOOL)coverglass_roleEnabled:(NSString *)role config:(CoverGlassConfig *)config {
    if (![config coverglass_isEnabled]) return NO;
    if ([role isEqualToString:CoverGlassRoleControlCenter]) {
        return [config coverglass_boolForKey:@"controlCenterEnabled" defaultValue:YES];
    }
    if ([role isEqualToString:CoverGlassRoleNotificationCenter]) {
        return [config coverglass_boolForKey:@"notificationCenterEnabled" defaultValue:YES];
    }
    return NO;
}

- (CoverGlassGlassView *)coverglass_glassInView:(UIView *)host {
    for (UIView *subview in host.subviews) {
        if (subview.tag == CoverGlassViewTag &&
            [subview isKindOfClass:[CoverGlassGlassView class]]) {
            return (CoverGlassGlassView *)subview;
        }
    }
    return nil;
}

- (void)coverglass_applyGlassToView:(UIView *)hostView role:(NSString *)role {
    if (!hostView) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassConfig *config = [CoverGlassConfig coverglass_shared];
        BOOL enabled = [self coverglass_roleEnabled:role config:config];
        if (!enabled) {
            [self coverglass_removeGlassFromView:hostView role:role];
            return;
        }

        [self.coverglass_hostViews addObject:hostView];
        [self coverglass_setRole:role forHostView:hostView];

        CoverGlassGlassView *glass = [self coverglass_glassInView:hostView];
        if (!glass) {
            glass = [[CoverGlassGlassView alloc] coverglass_initWithFrame:hostView.bounds];
            glass.tag = CoverGlassViewTag;
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                     UIViewAutoresizingFlexibleHeight;
            [hostView insertSubview:glass atIndex:0];
        }
        glass.frame = hostView.bounds;

        double intensity = [config coverglass_doubleForKey:@"glassIntensity" defaultValue:0.6];
        double veil = [config coverglass_doubleForKey:@"veilAlpha" defaultValue:0.08];
        double radius = [config coverglass_doubleForKey:@"cornerRadius" defaultValue:22.0];
        glass.coverglass_intensity = (CGFloat)fmax(0.0, fmin(1.0, intensity));
        glass.coverglass_veilAlpha = (CGFloat)fmax(0.0, fmin(0.5, veil));
        glass.coverglass_cornerRadius = (CGFloat)fmax(0.0, fmin(60.0, radius));
        [glass coverglass_refresh];
    });
}

- (void)coverglass_removeGlassFromView:(UIView *)hostView role:(NSString *)role {
    if (!hostView) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassGlassView *glass = [self coverglass_glassInView:hostView];
        [glass removeFromSuperview];
        [self.coverglass_hostViews removeObject:hostView];
    });
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
