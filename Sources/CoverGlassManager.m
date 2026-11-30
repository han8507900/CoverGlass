#import "CoverGlassManager.h"
#import "CoverGlassConfig.h"
#import "CoverGlassPreferences.h"
#import <objc/runtime.h>

NSString * const CoverGlassRoleControlCenter = @"controlCenter";
NSString * const CoverGlassRoleNotificationCenter = @"notificationCenter";

static NSInteger const CoverGlassViewTag = 0x474C4153; // "GLAS"

static char kCoverGlassRoleKey;
static char kCoverGlassGlassKey;
static char kCoverGlassRadiusKey;

// Read an object-typed private ivar without KVC (works on iOS 17 and is cheap
// enough for layout paths). Returns nil for anything that is not a UIView.
static UIView *coverglass_ivarView(id object, NSString *name) {
    if (!object || name.length == 0) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name.UTF8String);
    if (!ivar) return nil;
    const char *enc = ivar_getTypeEncoding(ivar);
    if (!enc || enc[0] != '@') return nil;
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:[UIView class]] ? (UIView *)value : nil;
}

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
        NSString *role = host ? objc_getAssociatedObject(host, &kCoverGlassRoleKey) : nil;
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
    id existing = objc_getAssociatedObject(host, &kCoverGlassGlassKey);
    if ([existing isKindOfClass:[CoverGlassGlassView class]] &&
        [(UIView *)existing superview] == host) {
        return (CoverGlassGlassView *)existing;
    }
    for (UIView *subview in host.subviews) {
        if (subview.tag == CoverGlassViewTag &&
            [subview isKindOfClass:[CoverGlassGlassView class]]) {
            objc_setAssociatedObject(host, &kCoverGlassGlassKey, subview, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return (CoverGlassGlassView *)subview;
        }
    }
    return nil;
}

- (void)coverglass_styleGlass:(CoverGlassGlassView *)glass
                          role:(NSString *)role
                        config:(CoverGlassConfig *)config {
    double intensity = [config coverglass_doubleForKey:@"glassIntensity" defaultValue:0.70];
    double veil = [config coverglass_doubleForKey:@"veilAlpha" defaultValue:0.07];
    double radius = [config coverglass_doubleForKey:@"cornerRadius" defaultValue:20.0];
    double edge = [config coverglass_doubleForKey:@"edgeAlpha" defaultValue:0.70];
    glass.coverglass_intensity = (CGFloat)fmax(0.0, fmin(1.0, intensity));
    glass.coverglass_veilAlpha = (CGFloat)fmax(0.0, fmin(0.6, veil));
    glass.coverglass_edgeAlpha = (CGFloat)fmax(0.0, fmin(1.0, edge));
    UIView *host = glass.superview;
    // Prefer the radius reported by the system's _setContinuousCornerRadius:
    // call (stored on the host). Fall back to layer.cornerRadius, then config.
    NSNumber *stored = host ? objc_getAssociatedObject(host, &kCoverGlassRadiusKey) : nil;
    CGFloat hostRadius = stored ? stored.doubleValue : (host ? host.layer.cornerRadius : 0.0);
    if (hostRadius < 0.5) hostRadius = (CGFloat)fmax(0.0, fmin(60.0, radius));
    glass.coverglass_cornerRadius = hostRadius;
    [glass coverglass_refresh];
}

// The caller passes the hooked system view (container). For control center we
// mount the glass on the real platter view so the glass shape follows the
// button. For notifications we mount on the content view itself.
- (void)coverglass_applyGlassToView:(UIView *)systemView
                                role:(NSString *)role
                          cornerRadius:(CGFloat)radius {
    if (!systemView || role.length == 0) return;

    UIView *host = systemView;
    if ([role isEqualToString:CoverGlassRoleControlCenter]) {
        UIView *platter = coverglass_ivarView(systemView, @"_moduleMaterialView");
        if (!platter) {
            // A module that draws its own platter has no _moduleMaterialView;
            // adding a rectangle here is exactly what caused square backdrops.
            return;
        }
        host = platter;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassConfig *config = [CoverGlassConfig coverglass_shared];
        if (![self coverglass_roleEnabled:role config:config]) {
            CoverGlassGlassView *old = [self coverglass_glassInView:host];
            [old removeFromSuperview];
            return;
        }

        // Remember the real continuous radius for this host.
        if (radius > 0.5) {
            objc_setAssociatedObject(host, &kCoverGlassRadiusKey, @(radius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        CoverGlassGlassView *glass = [self coverglass_glassInView:host];
        if (!glass) {
            CoverGlassRecipe recipe = [role isEqualToString:CoverGlassRoleNotificationCenter]
                ? CoverGlassRecipeNotification : CoverGlassRecipeControlCenter;
            glass = [CoverGlassGlassView coverglass_viewWithFrame:host.bounds recipe:recipe];
            glass.tag = CoverGlassViewTag;
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(host, &kCoverGlassGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self.coverglass_glassViews addObject:glass];
            [host insertSubview:glass atIndex:0];
        }
        objc_setAssociatedObject(host, &kCoverGlassRoleKey, role, OBJC_ASSOCIATION_COPY_NONATOMIC);
        glass.frame = host.bounds;
        [self coverglass_styleGlass:glass role:role config:config];
    });
}

- (void)coverglass_removeGlassFromView:(UIView *)hostView {
    if (!hostView) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CoverGlassGlassView *glass = [self coverglass_glassInView:hostView];
        [glass removeFromSuperview];
        objc_setAssociatedObject(hostView, &kCoverGlassGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.coverglass_glassViews removeObject:glass];
    });
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
