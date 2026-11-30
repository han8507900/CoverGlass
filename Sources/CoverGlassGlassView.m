#import "CoverGlassGlassView.h"

@interface CoverGlassGlassView ()
@property (nonatomic, strong) UIVisualEffectView *coverglass_blurView;
@property (nonatomic, strong) UIView *coverglass_veilView;
@property (nonatomic, strong) UIView *coverglass_edgeView;
@end

@implementation CoverGlassGlassView

+ (instancetype)coverglass_viewWithFrame:(CGRect)frame {
    CoverGlassGlassView *view = [[self alloc] initWithFrame:frame];
    if (view) {
        [view coverglass_buildSubviews];
    }
    return view;
}

// A system-blur effect: no private CAFilter, no entitlement, no background work.
// The style is picked from intensity instead of dialing a private blur radius,
// which keeps the view stable across iOS versions.
static UIBlurEffectStyle coverglass_styleForIntensity(CGFloat intensity) {
    if (intensity < 0.25) return UIBlurEffectStyleSystemUltraThinMaterial;
    if (intensity < 0.5)  return UIBlurEffectStyleSystemThinMaterial;
    if (intensity < 0.75) return UIBlurEffectStyleSystemMaterial;
    return UIBlurEffectStyleSystemThickMaterial;
}

- (void)coverglass_buildSubviews {
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor clearColor];
    self.clipsToBounds = YES;

    UIVisualEffectView *blur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    blur.frame = self.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blur.userInteractionEnabled = NO;
    [self addSubview:blur];
    self.coverglass_blurView = blur;

    UIView *veil = [[UIView alloc] initWithFrame:self.bounds];
    veil.backgroundColor = [UIColor whiteColor];
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    [self addSubview:veil];
    self.coverglass_veilView = veil;

    // A hairline light border approximates the glass edge highlight without
    // touching the layer's border (which would clip against the blur view).
    UIView *edge = [[UIView alloc] initWithFrame:self.bounds];
    edge.backgroundColor = [UIColor clearColor];
    edge.layer.borderWidth = 0.5;
    edge.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    edge.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    edge.userInteractionEnabled = NO;
    [self addSubview:edge];
    self.coverglass_edgeView = edge;

    _coverglass_cornerRadius = 22.0;
    _coverglass_intensity = 0.6;
    _coverglass_veilAlpha = 0.08;
    [self coverglass_refresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.coverglass_cornerRadius;
    self.coverglass_edgeView.layer.cornerRadius = self.coverglass_cornerRadius;
}

- (void)coverglass_refresh {
    self.layer.cornerRadius = self.coverglass_cornerRadius;
    self.coverglass_edgeView.layer.cornerRadius = self.coverglass_cornerRadius;
    self.coverglass_blurView.effect = [UIBlurEffect
        effectWithStyle:coverglass_styleForIntensity(self.coverglass_intensity)];
    self.coverglass_veilView.alpha = self.coverglass_veilAlpha;
}

@end
