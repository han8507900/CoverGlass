#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Owns glass views attached to system container views. Callers only pass a host
// view and a stable role key; the manager decides from the config snapshot
// whether that role should show glass and keeps the view in sync.
@interface CoverGlassManager : NSObject

+ (instancetype)coverglass_shared;

// Attach or refresh the glass backdrop for a host view and role.
// Safe to call repeatedly and from any thread; work is coalesced on main.
- (void)coverglass_applyGlassToView:(UIView *)hostView role:(NSString *)role;

// Detach any glass view previously installed by this manager from a host view.
- (void)coverglass_removeGlassFromView:(UIView *)hostView role:(NSString *)role;

@end

extern NSString * const CoverGlassRoleControlCenter;
extern NSString * const CoverGlassRoleNotificationCenter;
