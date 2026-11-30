#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "CoverGlassGlassView.h"

// Installs and refreshes glass backdrops on system views. The manager is the
// single owner of all CoverGlassGlassView instances and coalesces work on the
// main thread. Roles map to distinct system materials (CC modules vs notices).
@interface CoverGlassManager : NSObject

+ (instancetype)coverglass_shared;

// Attach (or refresh) the glass backdrop for a host view and role. Safe to
// call repeatedly; the manager is idempotent and keeps the glass behind the
// host's real content.
- (void)coverglass_applyGlassToView:(UIView *)hostView role:(NSString *)role;

// Remove any glass previously installed on the host view.
- (void)coverglass_removeGlassFromView:(UIView *)hostView;

// Re-read preferences and refresh every live glass view.
- (void)coverglass_reloadPreferences;

@end

extern NSString * const CoverGlassRoleControlCenter;
extern NSString * const CoverGlassRoleNotificationCenter;
