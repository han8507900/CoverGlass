#import "CoverGlassGlassView.h"
#import "CoverGlassPrivate.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface CoverGlassGlassView ()
@property (nonatomic, strong) UIView *coverglass_material;      // MTMaterialView or UIVisualEffectView fallback
@property (nonatomic, strong) UIView *coverglass_veil;          // soft white haze
@property (nonatomic, strong) UIView *coverglass_specular;      // top highlight band
@property (nonatomic, strong) UIView *coverglass_edge;          // gradient-like bright rim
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

// Build the system material layer. MTMaterialView gives the same blur the OS
// uses for CC modules / notifications, so it reads as native on iOS 17. If the
// private class or selector is unavailable, fall back to a public blur view.
- (UIView *)coverglass_makeMaterial {
    Class mt = objc_getClass("MTMaterialView");
    if (mt && [mt respondsToSelector:@selector(materialViewWithRecipe:configuration:)]) {
        NSInteger recipe = (self.coverglass_recipe == CoverGlassRecipeNotification) ? 1 : 8;
        UIView *material = (UIView *)((id (*)(Class, SEL, NSInteger, NSInteger))objc_msgSend)(
            mt, @selector(materialViewWithRecipe:configuration:), recipe, 1);
        if ([material isKindOfClass:[UIView class]]) {
            if ([material respondsToSelector:@selector(setWeighting:)]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(material, @selector(setWeighting:), 1.0);
            }
            return material;
        }
    }
    UIBlurEffectStyle style = (self.coverglass_recipe == CoverGlassRecipeNotification)
        ? UIBlurEffectStyleSystemThinMaterial
        : UIBlurEffectStyleSystemMaterial;
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:style]];
    return blur;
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

    // Soft white veil: lifts the glass and reads as the frosted "milk" layer.
    UIView *veil = [[UIView alloc] initWithFrame:self.bounds];
    veil.backgroundColor = [UIColor whiteColor];
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    [self addSubview:veil];
    self.coverglass_veil = veil;

    // Top specular band: a bright, fading strip at the top edge, like light
    // catching the rim of a glass slab. Two stacked bands give a softer falloff.
    UIView *specular = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 28)];
    specular.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    specular.userInteractionEnabled = NO;
    CAGradientLayer *specGrad = [CAGradientLayer layer];
    specGrad.frame = specular.bounds;
    specGrad.colors = @[(__bridge id)[UIColor colorWithWhite:1.0 alpha:0.55].CGColor,
                        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    specGrad.startPoint = CGPointMake(0.5, 0.0);
    specGrad.endPoint = CGPointMake(0.5, 1.0);
    [specular.layer addSublayer:specGrad];
    [self addSubview:specular];
    self.coverglass_specular = specular;

    // Bright rim: a 1px light border plus a subtle inner dark line for depth.
    UIView *edge = [[UIView alloc] initWithFrame:self.bounds];
    edge.backgroundColor = [UIColor clearColor];
    edge.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    edge.userInteractionEnabled = NO;
    edge.layer.borderWidth = 1.0;
    edge.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    edge.layer.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.25].CGColor;
    edge.layer.shadowRadius = 1.0;
    edge.layer.shadowOffset = CGSizeMake(0, 0.5);
    [self addSubview:edge];
    self.coverglass_edge = edge;

    _coverglass_cornerRadius = 20.0;
    _coverglass_intensity = 0.65;
    _coverglass_veilAlpha = 0.10;
    _coverglass_edgeAlpha = 0.45;
    [self coverglass_refresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat r = self.coverglass_cornerRadius;
    self.layer.cornerRadius = r;
    self.coverglass_edge.layer.cornerRadius = r;
    self.coverglass_specular.layer.cornerRadius = r;
    // Keep the specular band aligned to the top edge after resizing.
    self.coverglass_specular.frame = CGRectMake(0, 0, self.bounds.size.width, 28);
    for (CALayer *sub in self.coverglass_specular.layer.sublayers) {
        if ([sub isKindOfClass:[CAGradientLayer class]]) sub.frame = self.coverglass_specular.bounds;
    }
}

- (void)coverglass_refresh {
    CGFloat r = self.coverglass_cornerRadius;
    self.layer.cornerRadius = r;
    self.coverglass_edge.layer.cornerRadius = r;
    self.coverglass_specular.layer.cornerRadius = r;

    // Map intensity to the system material weighting when available.
    if ([self.coverglass_material respondsToSelector:@selector(setWeighting:)]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(self.coverglass_material,
            @selector(setWeighting:), (CGFloat)fmax(0.0, fmin(1.0, self.coverglass_intensity)));
    } else if ([self.coverglass_material isKindOfClass:[UIVisualEffectView class]]) {
        UIBlurEffectStyle style;
        if (self.coverglass_intensity < 0.25)      style = UIBlurEffectStyleSystemUltraThinMaterial;
        else if (self.coverglass_intensity < 0.5)  style = UIBlurEffectStyleSystemThinMaterial;
        else if (self.coverglass_intensity < 0.75) style = UIBlurEffectStyleSystemMaterial;
        else                                        style = UIBlurEffectStyleSystemThickMaterial;
        ((UIVisualEffectView *)self.coverglass_material).effect = [UIBlurEffect effectWithStyle:style];
    }

    self.coverglass_veil.alpha = (CGFloat)fmax(0.0, fmin(1.0, self.coverglass_veilAlpha));
    self.coverglass_edge.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:self.coverglass_edgeAlpha].CGColor;
}

@end
