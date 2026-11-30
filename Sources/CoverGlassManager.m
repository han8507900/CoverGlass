#import "CoverGlassManager.h"
#import "CoverGlassConfig.h"
#import "CoverGlassPreferences.h"
#import <objc/runtime.h>

NSString * const CoverGlassRoleControlCenter = @"controlCenter";
NSString * const CoverGlassRoleNotificationCenter = @"notificationCenter";

// Tag chosen to avoid collisions with system subview tags.
static NSInteger const CoverGlassViewTag = 0x474C4153; // "GLAS"

static void * const kCoverGlassRoleKey = &kCoverGlassRoleKey;
static void * const kCoverGlassGlassKey = &kCoverGlassGlassKey;

@interface CoverGlassManager ()
@property (nonatomic, strong) NSHashTable *coverglass_glassViews;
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
        _coverglass_glassViews = [NSHashTable weakObjectsHashTable];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(coverglass_preferencesChanged:)
            name:CoverGlassPreferencesChanged
            object:nil];
    }
    return self;
}

- (void)coverglass_preferencesChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self coverglass_reloadPreferences];
    });
}

- (void)coverglass_reloadPreferences {
    [[CoverGlassConfig coverglass_shared] coverglass_reload];
    CoverGlassConfig *config = [CoverGlassConfig coverglass_shared];
    for (CoverGlassGlassView *glass in [self.coverglass_glassViews allObjects]) {
        UIView *host = glass.superview;
        NSString *role = host ? objc_getAssociatedObject(host, kCoverGlassRoleKey) : nil;
        if (!role) continue;
        if (![self coverglass_roleEnabled:role config:config]) {
            [glass removeFromSuperview];
            continue;
        }
        [self coverglass_styleGlass:glass role:role config:config];
    }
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
    id existing = objc_getAssociatedObject(host, kCoverGlassGlassKey);
    if ([existing isKindOfClass:[CoverGlassGlassView class]] &&
        [(UIView *)existing superview] == host) {
        return (CoverGlassGlassView *)existing;
    }
    // Fallback: scan by tag for views created before association was set.
    for (UIView *subview in host.subviews) {
        if (subview.tag == CoverGlassViewTag &&
            [subview isKindOfClass:[CoverGlassGlassView class]]) {
            objc_setAssociatedObject(host, kCoverGlassGlassKey, subview, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return (CoverGlassGlassView *)subview;
        }
    }
    return nil;
}

- (void)coverglass_styleGlass:(CoverGlassGlassView *)glass
                          role:(NSString *)role
                        config:(CoverGlassConfig *)config {
    double intensity = [config coverglass_doubleForKey:@"glassIntensity" defaultValue:0.65];
    double veil = [config coverglass_doubleForKey:@"veilAlpha" defaultValue:0.10];
    double radius = [config coverglass_doubleForKey:@"cornerRadius" defaultValue:20.0];
    double edge = [config coverglass_doubleForKey:@"edgeAlpha" defaultValue:0.45];
    glass.coverglass_intensity = (CGFloat)fmax(0.0, fmin(1.0, intensity));
    glass.coverglass_veilAlpha = (CGFloat)fmax(0.0, fmin(0.6, veil));
    glass.coverglass_edgeAlpha = (CGFloat)fmax(0.0, fmin(1.0, edge));
    // Follow the host's real corner radius so the glass matches the module/card.
    CGFloat hostRadius = glass.superview.layer.cornerRadius;
    glass.coverglass_cornerRadius = hostRadius > 0.5 ? hostRadius : (CGFloat)fmax(0.0, fmin(60.0, radius));
    [glass coverglass_refresh];
}

- (void)coverglass_applyGlassToView:(UIView *)hostView role:(NSString *)role {
    if (!hostView || role.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassConfig *config = [CoverGlassConfig coverglass_shared];
        if (![self coverglass_roleEnabled:role config:config]) {
            CoverGlassGlassView *old = [self coverglass_glassInView:hostView];
            [old removeFromSuperview];
            return;
        }

        CoverGlassGlassView *glass = [self coverglass_glassInView:hostView];
        if (!glass) {
            CoverGlassRecipe recipe = [role isEqualToString:CoverGlassRoleNotificationCenter]
                ? CoverGlassRecipeNotification : CoverGlassRecipeControlCenter;
            glass = [CoverGlassGlassView coverglass_viewWithFrame:hostView.bounds recipe:recipe];
            glass.tag = CoverGlassViewTag;
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(hostView, kCoverGlassGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self.coverglass_glassViews addObject:glass];
            [hostView insertSubview:glass atIndex:0];
        }
        objc_setAssociatedObject(hostView, kCoverGlassRoleKey, role, OBJC_ASSOCIATION_COPY_NONATOMIC);
        glass.frame = hostView.bounds;
        [self coverglass_styleGlass:glass role:role config:config];
    });
}

- (void)coverglass_removeGlassFromView:(UIView *)hostView {
    if (!hostView) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassGlassView *glass = [self coverglass_glassInView:hostView];
        [glass removeFromSuperview];
        objc_setAssociatedObject(hostView, kCoverGlassGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.coverglass_glassViews removeObject:glass];
    });
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
