#import "CoverGlassGlassView.h"
#import "CoverGlassPrivate.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>

@interface CoverGlassGlassView ()
@property (nonatomic, strong) UIView *coverglass_veil;          // soft white haze
@property (nonatomic, strong) UIView *coverglass_specular;      // top highlight band
@property (nonatomic, strong) UIView *coverglass_edge;          // directional bright rim
@property (nonatomic, strong) CALayer *coverglass_backdrop;     // CABackdropLayer (live backdrop sample)
@property (nonatomic, assign) CoverGlassRecipe coverglass_recipe;
@end

// Private CoreAnimation filter factory (CAFilter is a private class but has
// been stable since iOS 7). Mirrors the Liquidify on-device pipeline:
//   CAFilter *f = [NSClassFromString(@"CAFilter") filterWithName:@"gaussianBlur"];
//   [f setValue:@(r) forKey:@"inputRadius"];
static id coverglass_filter(NSString *name) {
    Class cls = objc_getClass("CAFilter");
    if (!cls) return nil;
    if (![cls respondsToSelector:@selector(filterWithName:)]) return nil;
    return ((id (*)(Class, SEL, id))objc_msgSend)(cls, @selector(filterWithName:), name);
}

static void coverglass_setValue(id filter, id value, NSString *key) {
    if (!filter) return;
    @try {
        [filter setValue:value forKey:key];
    } @catch (__unused NSException *e) {
        // Filter/param not present on this iOS version; skip it.
    }
}

@implementation CoverGlassGlassView

+ (instancetype)coverglass_viewWithFrame:(CGRect)frame recipe:(CoverGlassRecipe)recipe {
    CoverGlassGlassView *view = [[self alloc] initWithFrame:frame];
    if (view) {
        view.coverglass_recipe = recipe;
        [view coverglass_buildSubviews];
    }
    return view;
}

// Build a live backdrop layer. CABackdropLayer samples whatever is behind the
// view every frame, so the wallpaper/notification stack shows through and can
// be warped by filters -- the core of the iOS 17 liquid-glass look.
- (CALayer *)coverglass_makeBackdropLayer {
    Class backdropCls = objc_getClass("CABackdropLayer");
    CALayer *layer = nil;
    if (backdropCls) {
        layer = [backdropCls layer];
    }
    if (!layer) {
        // Fallback: a UIVisualEffectView hosts a CABackdropLayer internally.
        UIVisualEffectView *vev = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight]];
        [vev layoutIfNeeded];
        for (UIView *sub in vev.subviews) {
            if ([NSStringFromClass([sub class]) rangeOfString:@"Backdrop"].location != NSNotFound) {
                for (CALayer *bl in sub.layer.sublayers) {
                    if ([NSStringFromClass([bl class]) rangeOfString:@"Backdrop"].location != NSNotFound) {
                        layer = bl;
                        break;
                    }
                }
                if (layer) break;
            }
        }
    }
    return layer;
}

// Install the refraction filter chain on the backdrop layer, matching the
// Liquidify iOS 17 pipeline: gaussianBlur -> lens -> colorSaturate.
- (void)coverglass_installFiltersOnLayer:(CALayer *)layer {
    if (!layer) return;

    // Match device scale so the sampled backdrop is sharp, not grainy.
    @try { [layer setValue:@([UIScreen mainScreen].scale) forKey:@"scale"]; } @catch (__unused NSException *e) {}

    NSMutableArray *filters = [NSMutableArray array];

    // 1) Gaussian blur -- the frosted body. Radius scales with intensity.
    id blur = coverglass_filter(@"gaussianBlur");
    if (blur) {
        coverglass_setValue(blur, @(MAX(1.0, self.coverglass_intensity * 18.0)), @"inputRadius");
        coverglass_setValue(blur, @YES, @"inputNormalizeEdges");
        [filters addObject:blur];
    }

    // 2) Lens -- refracts/bends the backdrop near edges (the "liquid" look).
    id lens = coverglass_filter(@"lens");
    if (lens) {
        coverglass_setValue(lens, @(MAX(0.0, self.coverglass_intensity * 0.12)), @"inputAmount");
        [filters addObject:lens];
    }

    // 3) Colour saturation -- keeps the refracted wallpaper vivid.
    id sat = coverglass_filter(@"colorSaturate");
    if (sat) {
        coverglass_setValue(sat, @(1.35), @"inputAmount");
        coverglass_setValue(sat, @YES, @"inputNormalizeEdges");
        [filters addObject:sat];
    }

    if (filters.count) {
        // `filters` is a private CALayer property -> set via KVC to compile.
        @try { [layer setValue:filters forKey:@"filters"]; } @catch (__unused NSException *e) {}
    }
}

// Directional rim: a vertical white gradient masked to a thin rounded-rect
// stroke. Top edge brightest, bottom faint -> reads as refracted light on
// glass (what a plain layer.borderColor cannot reproduce).
- (void)coverglass_buildEdgeLayerInView:(UIView *)edge radius:(CGFloat)radius {
    edge.backgroundColor = [UIColor clearColor];
    edge.layer.sublayers = nil;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = edge.bounds;
    grad.colors = @[(__bridge id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.15].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.65].CGColor];
    grad.locations = @[@0.0, @0.35, @0.7, @1.0];
    grad.startPoint = CGPointMake(0.5, 0.0);
    grad.endPoint = CGPointMake(0.5, 1.0);
    grad.cornerRadius = radius;
    if (@available(iOS 13.0, *)) grad.cornerCurve = kCACornerCurveContinuous;
    [edge.layer addSublayer:grad];

    CAShapeLayer *mask = [CAShapeLayer layer];
    CGFloat inset = 0.75;
    CGRect r = CGRectInset(edge.bounds, inset, inset);
    if (r.size.width < 2 || r.size.height < 2) r = edge.bounds;
    CGFloat mr = fmax(0.0, radius - inset);
    mask.path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:mr].CGPath;
    mask.fillColor = [UIColor clearColor].CGColor;
    mask.strokeColor = [UIColor blackColor].CGColor;
    mask.lineWidth = 1.6;
    grad.mask = mask;
}

- (void)coverglass_buildSubviews {
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor clearColor];
    self.clipsToBounds = YES;
    self.layer.masksToBounds = YES;

    // Live, filtered backdrop (shows + refracts the real background).
    CALayer *backdrop = [self coverglass_makeBackdropLayer];
    if (backdrop) {
        backdrop.frame = self.bounds;
        backdrop.contentsScale = [UIScreen mainScreen].scale;
        [self.layer insertSublayer:backdrop atIndex:0];
        [self coverglass_installFiltersOnLayer:backdrop];
        self.coverglass_backdrop = backdrop;
    }

    // Soft white veil: low alpha so the refracted wallpaper still reads.
    UIView *veil = [[UIView alloc] initWithFrame:self.bounds];
    veil.backgroundColor = [UIColor whiteColor];
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    [self addSubview:veil];
    self.coverglass_veil = veil;

    // Top specular band.
    UIView *specular = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 26)];
    specular.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    specular.userInteractionEnabled = NO;
    CAGradientLayer *specGrad = [CAGradientLayer layer];
    specGrad.frame = specular.bounds;
    specGrad.colors = @[(__bridge id)[UIColor colorWithWhite:1.0 alpha:0.40].CGColor,
                        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    specGrad.startPoint = CGPointMake(0.5, 0.0);
    specGrad.endPoint = CGPointMake(0.5, 1.0);
    [specular.layer addSublayer:specGrad];
    [self addSubview:specular];
    self.coverglass_specular = specular;

    // Directional bright rim.
    UIView *edge = [[UIView alloc] initWithFrame:self.bounds];
    edge.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    edge.userInteractionEnabled = NO;
    [self addSubview:edge];
    self.coverglass_edge = edge;

    _coverglass_cornerRadius = 20.0;
    _coverglass_intensity = 0.70;
    _coverglass_veilAlpha = 0.07;
    _coverglass_edgeAlpha = 0.70;
    [self coverglass_refresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.coverglass_cornerRadius;
    if (@available(iOS 13.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    self.coverglass_backdrop.frame = self.bounds;
    self.coverglass_specular.layer.cornerRadius = self.coverglass_cornerRadius;
    self.coverglass_specular.frame = CGRectMake(0, 0, self.bounds.size.width, 26);
    for (CALayer *sub in self.coverglass_specular.layer.sublayers) {
        if ([sub isKindOfClass:[CAGradientLayer class]]) sub.frame = self.coverglass_specular.bounds;
    }
    self.coverglass_edge.frame = self.bounds;
    [self coverglass_buildEdgeLayerInView:self.coverglass_edge radius:self.coverglass_cornerRadius];
    self.coverglass_edge.alpha = self.coverglass_edgeAlpha;
}

- (void)coverglass_refresh {
    self.layer.cornerRadius = self.coverglass_cornerRadius;
    if (@available(iOS 13.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    self.coverglass_edge.alpha = self.coverglass_edgeAlpha;
    self.coverglass_veil.alpha = (CGFloat)fmax(0.0, fmin(1.0, self.coverglass_veilAlpha));
    [self coverglass_installFiltersOnLayer:self.coverglass_backdrop];
    [self coverglass_buildEdgeLayerInView:self.coverglass_edge radius:self.coverglass_cornerRadius];
}

@end
