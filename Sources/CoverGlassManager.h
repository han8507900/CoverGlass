#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "CoverGlassGlassView.h"

// Installs and refreshes glass backdrops on system views. The manager is the
// single owner of all CoverGlassGlassView instances and coalesces work on the
// main thread. Roles map to distinct system materials (CC modules vs notices).
@interface CoverGlassManager : NSObject

+ (instancetype)coverglass_shared;

// Attach (or refresh) the glass backdrop for a hooked system view and role.
// `radius` is the real continuous corner radius reported by the system (CC
// modules); pass 0 when unknown. Idempotent and safe to call from layout.
- (void)coverglass_applyGlassToView:(UIView *)systemView
                                role:(NSString *)role
                          cornerRadius:(CGFloat)radius;

// Remove any glass previously installed on the host view.
- (void)coverglass_removeGlassFromView:(UIView *)hostView;

// Re-read preferences and refresh every live glass view.
- (void)coverglass_reloadPreferences;

@end

extern NSString * const CoverGlassRoleControlCenter;
extern NSString * const CoverGlassRoleNotificationCenter;
