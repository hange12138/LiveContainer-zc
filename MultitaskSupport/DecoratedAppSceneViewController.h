#pragma once

@import UIKit;
#import "FoundationPrivate.h"
#import "AppSceneViewController.h"

API_AVAILABLE(ios(16.0))
@interface DecoratedAppSceneViewController : UIViewController<AppSceneViewControllerDelegate>
@property(nonatomic) AppSceneViewController* appSceneVC;
@property(nonatomic) UIStackView *view;
@property(nonatomic) UIView *resizeHandle;
@property(nonatomic) UIView *tapOutsideScrim;

@property(nonatomic) BOOL isMaximized;
@property(nonatomic) CGFloat scaleRatio;
/// The container the window's app runs in.
@property(nonatomic, readonly) NSString *dataUUID;
/// Which half of the screen the window is snapped to: 0 floating,
/// 1 first half (top in portrait, left in landscape), 2 second half.
@property(nonatomic, readonly) NSInteger snapSlot;
- (instancetype)initWindowName:(NSString*)windowName bundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID rootVC:(UIViewController*)rootVC;
- (void)closeWindow;
- (void)maximizeWindow;
/// The window is coming back to the stage from the dock: if it
/// left a split screen by minimizing and its partner took the
/// whole screen meanwhile, the partner goes back to its half.
- (void)prepareToReturnToStage;
- (void)minimizeWindow;
/// Brings the window back out of its multitask dock icon, the way it went
/// in (zc's flyer animation).
- (void)restoreFromDock;
- (void)minimizeWindowPiP;
- (void)unminimizeWindowPiP;
- (void)updateVerticalConstraints;
- (void)updateVerticalConstraintsAnimated:(BOOL)animated;
/// Snaps the window into a half (1 or 2). With `showPicker`, the other
/// half offers the installed apps to open beside it, unless another
/// window already fills that half.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker NS_SWIFT_NAME(snap(toSlot:showPicker:));
/// The split picker was cancelled with the other half still empty:
/// this window takes the whole screen and drops its slot. The Home
/// Screen's own split picker (old zc desktop) cancels through here.
- (void)cancelSplitPicker;
/// The split screen shared by the two snapped windows: the first
/// half's share of the screen along the split (0.5 when a pair
/// starts), and the gap between the halves where the divider sits.
@property(class, nonatomic, readonly) CGFloat splitRatio;
@property(class, nonatomic, readonly) CGFloat splitGap;
/// Whether a visible window fills each half of `hostView`, so the
/// divider and the black backdrop behind the pair show.
+ (BOOL)hasSplitPairInHostView:(UIView *)hostView;
/// Moves the split to `ratio` (clamped so neither half gets too
/// small), resizing both snapped windows with it. With
/// `updateInsets`, the guests are told their new safe areas too —
/// on the divider letting go, rather than on every move.
+ (void)setSplitRatio:(CGFloat)ratio inHostView:(UIView *)hostView animated:(BOOL)animated updateInsets:(BOOL)updateInsets;
/// Swaps the two snapped windows between the halves, keeping each
/// the size it had (the ratio flips with them).
+ (void)swapSplitWindowsInHostView:(UIView *)hostView;
/// A touch landed at `point` (host coordinates), reported by the
/// host's hit test and by its window-level touch observer, which
/// never consumes the touch: expanded window controls shrink
/// back to the small capsule, which itself always shows, full
/// screen included, below the clock. Touches inside the guest
/// app itself never reach the host — the guest reports those
/// separately (see the implementation).
- (void)hostViewDidReceiveTouchAtPoint:(CGPoint)point isFrontmost:(BOOL)isFrontmost;
/// A status bar tap, as UIStatusBarManager reports it. Returns YES
/// only when the tap lands on the capsule's own ground inside the
/// status bar band (or while its menu is up): the nearest button
/// runs, or the small capsule expands. A tap on the clock or
/// anywhere else in the band neither expands nor shrinks the
/// always-showing controls; it stays the guest app's
/// scroll-to-top, as in a plain full-screen app.
- (BOOL)handleStatusBarTapAction:(UIAction *)action;

// Tap-outside scrim （挡板）: a tinted view over the guest scene, below
// the window controls and resize handle. While the multitask dock is
// expanded, the first outside tap lands on it and collapses the dock.
// Lives in this container — not in the key window — because the
// window-level scrim could not claim scene-area touches (backboardd
// gives them to the scene's remote layer), while views in this
// container above the scene provably receive touches.
- (void)setTapOutsideScrimVisible:(BOOL)visible;
@property(nonatomic, copy) void (^pidAvailableHandler)(NSNumber *pid, NSError *error);
@end
