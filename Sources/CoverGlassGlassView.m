#import "CoverGlassGlassView.h"
#import "CoverGlassPrivate.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface CoverGlassGlassView ()
@property (nonatomic, strong) UIView *coverglass_material;      // own blur (mainly for notifications)
@property (nonatomic, strong) UIView *coverglass_veil;          // soft white haze
@property (nonatomic, strong) UIView *coverglass_specular;      // top highlight band
@property (nonatomic, strong) UIView *coverglass_edge;          // directional bright rim (gradient + mask)
@property (nonatomic, assign) CoverGlassRecipe coverglass_recipe;
@end

@implementation CoverGlassGlassView

+ (instancetype)coverglass_viewWithFrame:(CGRect)frame recipe:(CoverGlassRecipe)recipe {
    CoverGlassGlassView *view = [[self alloc] initWithFrame:frame];
    if (view) {
        view.coverglass_recipe = recipe;
        [view coverglass_buildSubviews];
    }
    return view;
}

// A light, translucent material. The host platter already supplies the OS
// blur for control center, so this mainly matters for notification cards.
- (UIView *)coverglass_makeMaterial {
    Class mt = objc_getClass("MTMaterialView");
    if (mt && [mt respondsToSelector:@selector(materialViewWithRecipe:configuration:)]) {
        // Recipe 8 = ControlCenterModulesSheer (very light), 1 = Notifications.
        NSInteger recipe = (self.coverglass_recipe == CoverGlassRecipeNotification) ? 1 : 8;
        UIView *material = (UIView *)((id (*)(Class, SEL, NSInteger, NSInteger))objc_msgSend)(
            mt, @selector(materialViewWithRecipe:configuration:), recipe, 1);
        if ([material isKindOfClass:[UIView class]]) {
            if ([material respondsToSelector:@selector(setWeighting:)]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(material, @selector(setWeighting:), 0.6);
            }
            return material;
        }
    }
    UIBlurEffectStyle style = (self.coverglass_recipe == CoverGlassRecipeNotification)
        ? UIBlurEffectStyleSystemThinMaterial
        : UIBlurEffectStyleSystemUltraThinMaterial;
    return [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:style]];
}

// Directional rim: a vertical white gradient masked to a thin rounded-rect
// stroke. Top edge is brightest, bottom edge faint -> reads as refracted light
// on glass. This is what a plain layer.borderColor cannot reproduce.
- (void)coverglass_buildEdgeLayerInView:(UIView *)edge radius:(CGFloat)radius {
    edge.backgroundColor = [UIColor clearColor];
    edge.layer.sublayers = nil;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = edge.bounds;
    grad.colors = @[(__bridge id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
                    (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.55].CGColor];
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
    mask.lineWidth = 1.5;
    grad.mask = mask;
}

- (void)coverglass_buildSubviews {
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor clearColor];
    self.clipsToBounds = YES;
    self.layer.masksToBounds = YES;

    UIView *material = [self coverglass_makeMaterial];
    material.frame = self.bounds;
    material.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    material.userInteractionEnabled = NO;
    [self addSubview:material];
    self.coverglass_material = material;

    // Soft white veil: low alpha so the glass stays translucent.
    UIView *veil = [[UIView alloc] initWithFrame:self.bounds];
    veil.backgroundColor = [UIColor whiteColor];
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    [self addSubview:veil];
    self.coverglass_veil = veil;

    // Top specular band: bright, fading strip at the top edge.
    UIView *specular = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 26)];
    specular.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    specular.userInteractionEnabled = NO;
    CAGradientLayer *specGrad = [CAGradientLayer layer];
    specGrad.frame = specular.bounds;
    specGrad.colors = @[(__bridge id)[UIColor colorWithWhite:1.0 alpha:0.45].CGColor,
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

    if ([self.coverglass_material respondsToSelector:@selector(setWeighting:)]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(self.coverglass_material,
            @selector(setWeighting:), (CGFloat)fmax(0.0, fmin(1.0, self.coverglass_intensity * 0.9)));
    } else if ([self.coverglass_material isKindOfClass:[UIVisualEffectView class]]) {
        UIBlurEffectStyle style;
        if (self.coverglass_intensity < 0.25)      style = UIBlurEffectStyleSystemUltraThinMaterial;
        else if (self.coverglass_intensity < 0.5)  style = UIBlurEffectStyleSystemThinMaterial;
        else if (self.coverglass_intensity < 0.75) style = UIBlurEffectStyleSystemMaterial;
        else                                        style = UIBlurEffectStyleSystemThickMaterial;
        ((UIVisualEffectView *)self.coverglass_material).effect = [UIBlurEffect effectWithStyle:style];
    }

    self.coverglass_veil.alpha = (CGFloat)fmax(0.0, fmin(1.0, self.coverglass_veilAlpha));
    [self coverglass_buildEdgeLayerInView:self.coverglass_edge radius:self.coverglass_cornerRadius];
}

@end
