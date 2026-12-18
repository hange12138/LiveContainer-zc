#import "DecoratedAppSceneViewController.h"
#import "ResizeHandleView.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "AppSceneViewController.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "PiPManager.h"
#import "VirtualWindowsHostView.h"
#import "../LiveContainer/Localization.h"
#import "utils.h"
#include <notify.h>

// The strip along the top of a window that drags it, as in
// zContainer: a transparent view over the content's top edge — the
// app shows through it and is told to keep it clear (see
// applyWindowedInsetsToSettings:) — with the traffic-light capsule
// floating over its leading end. There is no window bar; the
// capsule is the only window control. The strip is a real view
// above the guest scene, not a gesture on the window: touches on
// the scene go straight to the guest, past the window, so a
// window-level gesture never sees a drag that starts on the app
// (which is why the strip used to feel missing), while a view above
// the scene provably receives its touches, as the tap-outside
// scrim does. Full screen there is no strip and no drag.
static const CGFloat LCWindowTopStripHeight = 44;
// The resize handle's invisible square inside the window's
// bottom-right corner. The drawn arc sits in its bottom-right
// 28 points (ResizeHandleView anchors it there), so growing
// the square only grows the grab area inward, never the arc.
// It used to be 44, and clear: in this window stack a fully
// clear view does not claim touches over the guest scene (see
// the drag strip and the tap-outside scrim), so in practice
// only the arc itself grabbed, a few points wide at the very
// corner. The handle now carries the same faint tint as the
// strip, so the whole square claims its touches, and
// LCWindowView below lets it also take touches a little past
// the corner, where fingers aiming at the arc often land.
// 38 inside plus 12 past the corner is a 50-point grab in
// each direction (60 read too greedy on device, eating the
// guest's bottom-right controls; 50 is the settled size):
// bigger than the old clear 44 in effect, since tinted it
// is claimable over its whole square, which the clear 44
// never was — while the 64-plus-28 (92) it briefly was
// swallowed the guest's bottom-right buttons outright. The
// arc's own square is the bottom-right 28, so 38 still
// leaves 10 points of grab inward of it on the top and
// left, and 12 past the corner still catches a finger
// landing just outside the arc (drawn ~6 points inside the
// edge) without reaching far into whatever sits behind the
// window. The guest keeps everything outside the corner
// 38x38. The drawn arc itself is unchanged.
static const CGFloat LCResizeHandleSize = 38;
static const CGFloat LCResizeHandleOuterSlop = 12;
// How far past the expanded capsule a touch still counts as
// the nearest button's, and the size of each button's own hit
// frame, centred on its 18-point dot. The dots pitch 24
// points apart, so the frames overlap and the capsule's hit
// test gives the touch to the nearest centre; the frames'
// size is what VoiceOver and touch-up-inside see.
static const CGFloat LCLightsExpandedSlopX = 16;
static const CGFloat LCLightsExpandedSlopY = 14;
// The expanded capsule reaches further right and down than
// left and up: the green (full-screen) dot is the rightmost
// button and the one fingers overshoot, so its side gets
// 22 points of slop and the capsule's underside 18, while
// the left/top keep 16/14. The capsule's position does not
// move; only its hit ground grows on the green side.
static const CGFloat LCLightsExpandedSlopRight = 22;
static const CGFloat LCLightsExpandedSlopBottom = 18;
static const CGSize LCLightsButtonHitSize = {32, 44};
static const CGFloat LCWindowCornerRadius = 28;
// Tucking a floating window into the screen edge (zc2.0 side pull): past
// half the window out of the safe area, or flung sideways, it tucks away
// leaving a sliver with a glass handle; a tap or pull brings it back.
static const CGFloat LCStashTabWidth = 30.0;
static const CGFloat LCStashFlingVelocity = 1100.0;
static const CGFloat LCStashOffscreenShare = 0.5;
static const CGFloat LCStashReturnMargin = 6.0;
// Going into / coming out of the multitask dock: the window's picture
// travels to/from its icon in the dock (zc's flyer animation).
static const NSTimeInterval LCDockAnimationDuration = 0.45;
static const CGFloat LCDockFadeShare = 0.35;
// The gap between the two halves of a split screen, where the
// divider pill sits. Kept narrow; the divider's touch area reaches
// into the windows around the pill instead.
static const CGFloat LCSplitGap = 4;
// The least room a half of a split screen gets along the split,
// which bounds how far the divider slides.
static const CGFloat LCSplitMinimumLength = 160;
// How close to an edge the finger has to come for a dragged window
// to snap there, as zContainer's snap manager has it. The bottom's
// reaches furthest, since a finger holding a tall window's top
// strip can't get near the bottom edge.
static const CGFloat LCSnapTopZone = 44;
static const CGFloat LCSnapBottomZone = 110;
static const CGFloat LCSnapSideZone = 40;
// Leaving a snap zone takes travelling 24 points back out
// of it (bottom 110 -> 134, top 44 -> 68, side 40 -> 64):
// with one boundary, a finger resting near it flickered
// the preview in and out on every move, and each flicker
// restarted the preview's blur animation — the stutter
// dragging toward the lower half. Entering still takes
// the zones above; only leaving is lazier.
static const CGFloat LCSnapExitHysteresis = 24;
// How long the controls stay expanded when a window first opens,
// before shrinking back to the small capsule on their own. That is
// the only timed collapse: controls opened by hand stay until
// something else is touched. Full screen is no different: the
// small capsule stays showing below the clock, never hidden.
static const NSTimeInterval LCControlsFirstOpenDuration = 6.0;
// The resize handle draws itself in the Home indicator's
// luma-dodging material (ResizeHandleView, as zContainer):
// black over a light guest, white over a dark one, gray
// while it cannot tell. No snapshot sampling here.
// A touch inside the guest app goes straight to it, past this
// window, so the guest says so with a Darwin notification named
// for its container, as zContainer's guest hook does
// (UIApplication sendEvent: posting
// "com.kdt.ncontainer.windowTouched.<dataUUID>"), and the
// controls collapse for it without the touch being touched.
static const char *LCWindowTouchedNotificationPrefix = "com.kdt.ncontainer.windowTouched.";
// The first half's share of the screen along the split, shared by
// the two snapped windows and the divider between them. A new pair
// starts even; the divider moves it; swapping flips it.
static CGFloat LCSplitRatio = 0.5;

/// A window's outer view. Its one job beyond UIStackView's is
/// the resize handle's reach past the window's bottom-right
/// corner: a finger aiming at the arc, which sits a few points
/// inside the corner, often lands just outside the window,
/// where the desktop or the guest behind would take it. As
/// zContainer's LCWindowView does, the window claims that
/// strip and hands it to the handle. Nowhere while the handle
/// doesn't show, as full screen or in a half.
@interface LCWindowView : UIStackView
@property(nonatomic, weak) UIView *resizeHandle;
@end

@implementation LCWindowView
- (CGRect)resizeGrabArea {
    UIView *handle = self.resizeHandle;
    if (!handle || handle.hidden || handle.alpha < 0.01 || !handle.userInteractionEnabled) {
        return CGRectNull;
    }
    CGRect area = handle.frame;
    area.size.width += LCResizeHandleOuterSlop;
    area.size.height += LCResizeHandleOuterSlop;
    return area;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return [super pointInside:point withEvent:event]
        || CGRectContainsPoint([self resizeGrabArea], point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.hidden && self.alpha >= 0.01 && self.userInteractionEnabled
        && CGRectContainsPoint([self resizeGrabArea], point)) {
        return self.resizeHandle;
    }
    return [super hitTest:point withEvent:event];
}
@end

/// One traffic-light button. Its frame is already wider than
/// its dot; pointInside reaches further still, so a touch the
/// capsule routed here from its slop still counts as inside
/// for touch-up-inside instead of ending as touch-up-outside
/// and firing nothing.
@interface LCTrafficLightButton : UIButton
/// How far past this button's right edge a touch still
/// counts as inside it. The green button carries the
/// capsule's wider right slop (22); the others keep 16.
@property(nonatomic) CGFloat rightSlop;
@end

@implementation LCTrafficLightButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat rightSlop = self.rightSlop > 0 ? self.rightSlop : LCLightsExpandedSlopX;
    CGRect area = CGRectMake(-LCLightsExpandedSlopX, -LCLightsExpandedSlopY,
                             self.bounds.size.width + LCLightsExpandedSlopX + rightSlop,
                             self.bounds.size.height + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
    return CGRectContainsPoint(area, point);
}
@end

/// The traffic-light capsule's container. The dots are small and
/// close together, so it takes touches a little past its edges, and
/// while expanded gives a touch to the nearest button rather than
/// leaving each button only its own small square (as zContainer's
/// capsule does). While closed the buttons are disabled and the
/// capsule as a whole takes the tap that expands it.
@interface LCTrafficLightsView : UIView
@property(nonatomic) NSArray<UIButton *> *buttons;
@property(nonatomic) BOOL expanded;
@end

@implementation LCTrafficLightsView
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect area = self.expanded
        ? CGRectMake(-LCLightsExpandedSlopX, -LCLightsExpandedSlopY,
                     self.bounds.size.width + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                     self.bounds.size.height + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom)
        : CGRectInset(self.bounds, -12, -12);
    return CGRectContainsPoint(area, point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.expanded || self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled
        || ![self pointInside:point withEvent:event]) {
        return [super hitTest:point withEvent:event];
    }
    // Nearest by where the buttons are drawn, not where their
    // model frames already are: expanding is a 0.45s spring,
    // and the green dot travels furthest in it (about 19
    // points right from the closed capsule, against red's 9
    // left), so a tap on the still-moving green dot used to
    // land on yellow's model centre. The point arrives in
    // model coordinates; shift it by the capsule's own
    // presentation offset to compare like with like.
    CGPoint visualPoint = point;
    CALayer *capsulePresentation = self.layer.presentationLayer;
    if (capsulePresentation) {
        visualPoint.x += self.frame.origin.x - capsulePresentation.frame.origin.x;
        visualPoint.y += self.frame.origin.y - capsulePresentation.frame.origin.y;
    }
    UIButton *nearest = nil;
    CGFloat nearestDistance = CGFLOAT_MAX;
    for (UIButton *button in self.buttons) {
        CALayer *presentation = button.layer.presentationLayer;
        CGPoint center = presentation
            ? CGPointMake(CGRectGetMidX(presentation.frame), CGRectGetMidY(presentation.frame))
            : button.center;
        CGFloat distance = hypot(visualPoint.x - center.x, visualPoint.y - center.y);
        if (distance < nearestDistance) {
            nearestDistance = distance;
            nearest = button;
        }
    }
    return nearest ?: [super hitTest:point withEvent:event];
}
@end

@interface DecoratedAppSceneViewController() <UIContextMenuInteractionDelegate>
@property(nonatomic) NSArray* activatedVerticalConstraints;
@property(nonatomic, readwrite) NSString* dataUUID;
@property(nonatomic) int pid;
@property(nonatomic) CGRect originalFrame;

// zContainer-style window controls: the red/yellow/green dots live
// in a Liquid Glass capsule floating over the window's top-left
// corner (closed, a small 41x22 capsule with three muted dots;
// tapped, 80x32 with three bright buttons). It is an overlay only
// and never takes layout space from the app. A long press on it
// shows the window menu (full screen / halves / small window, PID,
// picture in picture, scale), as in zContainer.
@property(nonatomic) LCTrafficLightsView *lightsView;
@property(nonatomic) UIVisualEffectView *lightsGlassView;
/// The closed capsule's expand tap. Disabled while expanded,
/// so it never competes with the buttons' own touches.
@property(nonatomic) UITapGestureRecognizer *lightsTapGesture;
@property(nonatomic) NSArray<UIButton *> *trafficButtons;
@property(nonatomic) NSArray<UIView *> *trafficDots;
/// The iPad-style glyphs inside the enlarged red/yellow/green buttons
/// (xmark / minus / diagonal expand arrows). Hidden while the capsule is
/// closed, they show only when the controls are expanded.
@property(nonatomic) NSArray<UIImageView *> *trafficGlyphs;
@property(nonatomic) BOOL lightsExpanded;
/// Counts timed collapses/hides, so only the latest one's timer
/// acts; any interaction with the controls cancels the pending one
/// by bumping the count.
@property(nonatomic) NSUInteger lightsTimerGeneration;
/// When the controls last expanded or shrank, so the several
/// paths a single touch can take (host hit test, guest touch
/// notification) do not undo the transition it just caused.
@property(nonatomic) NSTimeInterval lastLightsTransitionTime;

// Split-screen snap: 0 = floating small window, 1 = first half
// (top in portrait, left in landscape), 2 = second half.
// frameBeforeSnap is the small-window frame to return to, so a
// window can be both split and small. While one half waits for
// its app, splitPickerVC shows the installed apps in it.
@property(nonatomic, readwrite) NSInteger snapSlot;
@property(nonatomic) CGRect frameBeforeSnap;
@property(nonatomic) UIView *snapPreviewView;
/// The half the snap preview is showing for, 0 when it is not
/// showing, so a drag along an edge does not restart its
/// appearance animation on every move.
@property(nonatomic) NSInteger snapPreviewSlot;
@property(nonatomic) UIViewController *splitPickerVC;
@property(nonatomic) NSInteger splitPickerSlot;
@property(nonatomic) bool isAppTerminationRequested;
@property(nonatomic) BOOL isMinimizing;
/// Tucked into the left or right screen edge, showing only a sliver with a
/// glass handle; a tap or pull brings it back out.
@property(nonatomic, readwrite) BOOL isStashed;
/// Whether a tucked-away window is tucked into the left side.
@property(nonatomic) BOOL stashesLeft;
/// The handle over the sliver left on screen while stashed.
@property(nonatomic) UIVisualEffectView *stashTab;
/// The picture of the window while it flies into the multitask dock.
@property(nonatomic, weak) UIView *dockFlyer;
/// The transparent drag strip over the content's top edge.
@property(nonatomic) UIView *topStripView;
/// The half this window was dragged out of, while a drag runs, so
/// letting go over the other half swaps with its window.
@property(nonatomic) NSInteger dragOriginSlot;
/// The Darwin-notification registration for guest-app touches.
@property(nonatomic) int guestTouchNotifyToken;
@property(nonatomic) BOOL isListeningForGuestTouches;
/// Whether the capsule's long-press menu is up: touches on it
/// must not collapse the controls under it.
@property(nonatomic) BOOL lightsMenuUp;
/// Split-screen linkage: while this window fills the screen
/// because its split partner closed, minimized or shrank to a
/// small window, the partner's container — so the partner coming
/// back (or snapping again) puts this window back in its half.
/// Nil for a window maximized by hand, and when the partner
/// closed for good.
@property(nonatomic, copy) NSString *splitLinkagePartnerUUID;
/// Set while another window takes this window's half and floats
/// it to make room: the partner in the other half stays put
/// instead of taking the whole screen.
@property(nonatomic) BOOL suppressSplitLinkage;
/// Opening straight into a half from the split-screen picker.
/// The launch path centres every non-maximized window after
/// creating it, which would pull this one out of its half to the
/// middle of the screen and then snap it back; while this is set,
/// layout puts the frame back in the half at once, so the
/// entrance animation lands in the half directly.
@property(nonatomic) BOOL isOpeningIntoSplitSlot;
/// A floating-window drag is running: layout passes the
/// drag itself triggers must not re-place the capsule on
/// every move (it does not move with the window), so
/// viewDidLayoutSubviews skips it until the drag ends.
@property(nonatomic) BOOL isDraggingFloatingWindow;
/// The drag's finger tracking, in the host's coordinates:
/// where the finger last was, and the whole travel since
/// the drag began. The travel rides on the view's
/// transform while the drag runs (see moveWindow:) and is
/// baked into the frame when it ends, so a move never
/// writes the frame — no layout pass, no safe-area
/// recompute, no scene-geometry sync per move.
@property(nonatomic) CGPoint dragLastFingerLocation;
@property(nonatomic) CGPoint dragTranslation;
/// The transform the window carried when the drag began
/// (identity in every resting state), restored when the
/// travel is baked into the frame at the drag's end.
@property(nonatomic) CGAffineTransform dragBaseTransform;
/// The snap half the drag last previewed (-1 before the
/// first judgement), so a move inside one zone does not
/// re-ask the preview to show or hide itself.
@property(nonatomic) NSInteger dragSnapSlot;
/// The capsule state layoutTrafficLightsAnimated: last
/// laid out, so a layout pass that changes nothing the
/// capsule depends on writes nothing (see there).
@property(nonatomic) BOOL lastLightsLayoutExpanded;
@property(nonatomic) BOOL hasLaidOutLights;
/// A frame animation (restore / maximize either way /
/// settings-driven windowed placement) is running: scene
/// settings callbacks arriving mid-flight must not grab
/// the frame back, so they apply insets only and the
/// animation's completion writes the final frame.
@property(nonatomic) BOOL isWindowFrameTransitioning;
/// Where the resizing finger last was, in the host's
/// coordinates, so each move applies its own delta.
@property(nonatomic) CGPoint lastResizeLocation;
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action;
- (void)trafficLightButtonTapped:(UIButton *)sender;
- (void)bounceTrafficLightAtIndex:(NSInteger)index;
- (void)performTrafficLightActionAtIndex:(NSInteger)index;
- (void)layoutTrafficLightsAnimated:(BOOL)animated;
- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated;
- (void)updateLightsVisibility;
- (void)dismissLights;
- (void)scheduleLightsAutoDismissAfter:(NSTimeInterval)duration;
- (void)cancelLightsAutoDismiss;
- (CGRect)snapFrameForSlot:(NSInteger)slot;
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location;
- (void)restoreSmallWindow;
- (void)hideSnapPreview;
- (void)showSplitPickerForOtherHalf;
- (void)dismissSplitPicker;
- (NSArray<UIMenuElement *> *)windowMenuElements;
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)refreshSplitDivider;
- (void)raiseWindowForTouch;
- (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot;
- (void)relayoutSplitFrameAnimated:(BOOL)animated updateInsets:(BOOL)updateInsets;
- (void)promoteSplitPartnerToFullScreenCanReturn:(BOOL)canReturn;
- (DecoratedAppSceneViewController *)splitLinkagePartnerWindow;
- (BOOL)restoreSplitLinkagePartnerToSlot:(NSInteger)slot;
- (void)clearSplitLinkageMarkersForPartnerUUID:(NSString *)partnerUUID;
- (void)listenForGuestTouches;
- (void)guestAppWasTouched;
// Declared here so every call site sees a prototype, including
// the ones above these methods' definitions further down the
// file (an undeclared method on a typed receiver only warns,
// with the return type defaulting to id).
- (void)setupDecoratedView;
- (void)updateWindowCornerMask;
- (void)cancelSplitPicker;
- (void)lightsCapsuleTapped;
- (UIView *)scaleSliderViewWithTitle:(NSString *)title min:(CGFloat)minValue max:(CGFloat)maxValue value:(CGFloat)initialValue stepInterval:(CGFloat)step;
- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider;
- (void)showSnapPreviewForSlot:(NSInteger)slot;
- (BOOL)isSnapSlotOccupied:(NSInteger)slot;
- (void)splitPickerPickedContainer:(NSString *)container bundlePath:(NSString *)bundlePath slot:(NSInteger)slot;
- (void)tapOutsideScrimTapped;
- (void)moveWindow:(UIPanGestureRecognizer *)sender;
- (void)lc_applyDragTranslation;
- (void)lc_bakeDragTranslation;
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger;
- (void)resizeWindow:(UILongPressGestureRecognizer *)sender;
- (void)updateOriginalFrame;
- (CGRect)lc_clampedFloatingFrame:(CGRect)frame;
- (CGRect)lc_originalFrameForFloatingFrame:(CGRect)frame;
- (CGRect)lc_floatingFrameFromOriginalFrame;
- (void)lc_ensureSnapPreviewView;
- (void)lc_settleFloatingWindowAfterDrag;
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (UIView *)pictureOfWindow;
- (void)hideInDock;
- (void)restoreFromDock;
- (CGFloat)scaleIntoRect:(CGRect)rect;
- (CGRect)stashArea;
- (NSInteger)stashSideForVelocity:(CGPoint)velocity flung:(BOOL)flung;
- (CGRect)stashedFrameIntoLeftSide:(BOOL)left fromFrame:(CGRect)frame;
- (CGRect)frameOutOfStash:(CGRect)frame;
- (void)stashIntoLeftSide:(BOOL)left;
- (void)unstashAnimated:(BOOL)animated;
- (void)leaveStashForDrag;
- (void)stashTabTapped;
- (void)showStashTab;
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded;
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length;
@end

@implementation DecoratedAppSceneViewController
- (instancetype)initWindowName:(NSString*)windowName bundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID rootVC:(UIViewController*)rootVC {
    self = [super initWithNibName:nil bundle:nil];
    self.view = [[LCWindowView alloc] initWithFrame:self.view.frame];
    [MultitaskDockManager.shared.windowHostingView addSubview:self.view];
    [rootVC addChildViewController:self];

    _dataUUID = dataUUID;
    _scaleRatio = 1.0;
    // A one-shot override from a "launch in a small window"
    // menu action wins over the global default below and is
    // consumed here. It carries a timestamp and expires after
    // 30 seconds: a launch that never creates a window (the app
    // was already on stage and only came to the front) leaves it
    // behind, and a stale override must not leak into a later,
    // unrelated launch.
    NSNumber *maximizedOverride = [NSUserDefaults.lcUserDefaults objectForKey:@"LCNextLaunchMaximizedOverride"];
    NSTimeInterval overrideAge = NSDate.timeIntervalSinceReferenceDate - [NSUserDefaults.lcUserDefaults doubleForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    if (maximizedOverride != nil && overrideAge < 30) {
        _isMaximized = maximizedOverride.boolValue;
    } else {
        _isMaximized = [NSUserDefaults.lcUserDefaults boolForKey:@"LCLaunchMultitaskMaximized"];
    }
    if (maximizedOverride != nil) {
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverride"];
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    }
    // Picked in the split-screen picker: this window opens in the
    // half that was waiting for it, whatever the defaults say.
    NSInteger pendingSplitSlot = [MultitaskManager consumePendingSplitSlot];
    if (pendingSplitSlot == 1 || pendingSplitSlot == 2) {
        _snapSlot = pendingSplitSlot;
        _isMaximized = NO;
        _isOpeningIntoSplitSlot = YES;
    }
    [self listenForGuestTouches];
    _appSceneVC = [[AppSceneViewController alloc] initWithBundleId:bundleId dataUUID:dataUUID delegate:self];
    self.title = windowName;
    [self setupDecoratedView];

    [MultitaskDockManager.shared addRunningApp:windowName appUUID:dataUUID view:self.view];

    // The traffic-light capsule, zContainer style: a Liquid Glass
    // capsule holding the red/yellow/green dots. Closed it is a
    // small 41x22 capsule with three muted 6pt dots; a tap opens
    // it to 80x32 with three bright 18pt buttons (close /
    // minimize / full screen, zContainer's phone metrics). It
    // floats over the content and takes no layout space. Before
    // iOS 26 the capsule is a thin material blur, as zContainer
    // falls back.
    LCTrafficLightsView *lightsView = [[LCTrafficLightsView alloc] initWithFrame:CGRectMake(0, 0, 41, 22)];
    // The faintest tint: fully clear views do not claim
    // touches over the guest scene in this window stack (the
    // drag strip carries the same tint), and the glass below
    // takes no touches itself, so without it only the dots'
    // own pixels were reliably the capsule's and near misses
    // fell through to the app, which then shrank the controls
    // instead. Not clipped to the capsule's shape, so the
    // glass keeps whatever shadow it casts past its frame.
    lightsView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
    self.lightsView = lightsView;
    UIVisualEffect *lightsEffect;
    if (@available(iOS 26.0, *)) {
        lightsEffect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    } else {
        lightsEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    UIVisualEffectView *lightsGlassView = [[UIVisualEffectView alloc] initWithEffect:lightsEffect];
    lightsGlassView.userInteractionEnabled = NO;
    // Half-transparent glass while closed, so the small capsule
    // barely covers the app under it.
    lightsGlassView.alpha = 0.85;
    if (@available(iOS 26.0, *)) {
        lightsGlassView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    } else {
        lightsGlassView.clipsToBounds = YES;
        lightsGlassView.layer.cornerCurve = kCACornerCurveContinuous;
    }
    self.lightsGlassView = lightsGlassView;
    [lightsView addSubview:lightsGlassView];
    // Muted while closed, bright while open: zContainer's iPadOS
    // colours, in close/minimize/full-screen order.
    NSArray<UIColor *> *mutedColors = @[
        [UIColor colorWithRed:0.878 green:0.451 blue:0.400 alpha:1],
        [UIColor colorWithRed:0.933 green:0.761 blue:0.380 alpha:1],
        [UIColor colorWithRed:0.478 green:0.765 blue:0.380 alpha:1],
    ];
    NSArray<NSString *> *lightLabels = @[@"Close", @"Minimize", @"Full Screen"];
    NSMutableArray<UIButton *> *trafficButtons = [NSMutableArray array];
    NSMutableArray<UIView *> *trafficDots = [NSMutableArray array];
    NSMutableArray<UIImageView *> *trafficGlyphs = [NSMutableArray array];
    NSArray<NSString *> *glyphSymbols = @[@"xmark", @"minus", @"arrow.up.left.and.arrow.down.right"];
    for (NSInteger index = 0; index < 3; index++) {
        UIButton *button = [self trafficLightButtonWithColor:mutedColors[index] action:@selector(trafficLightButtonTapped:)];
        button.tag = index;
        if (index == 2) {
            // Green: the wider right slop, so a finger
            // overshooting the capsule's right end still
            // lands on full screen.
            ((LCTrafficLightButton *)button).rightSlop = LCLightsExpandedSlopRight;
        }
        button.accessibilityLabel = lightLabels[index];
        // Closed, the capsule as a whole takes the tap that opens
        // it; the buttons only take taps open.
        button.userInteractionEnabled = NO;
        // iPadOS-style glyph inside the dot: shown only in the
        // enlarged 18pt controls. Added after the dot so the
        // dot stays button.subviews.firstObject.
        UIImage *symbol = [UIImage systemImageNamed:glyphSymbols[index]
                                 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:8.5
                                                                                                     weight:UIImageSymbolWeightBold]];
        UIImageView *glyph = [[UIImageView alloc] initWithImage:symbol];
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        glyph.tintColor = [UIColor colorWithWhite:0 alpha:0.78];
        glyph.userInteractionEnabled = NO;
        glyph.alpha = 0;
        glyph.hidden = YES;
        [button addSubview:glyph];
        [lightsView addSubview:button];
        [trafficButtons addObject:button];
        [trafficDots addObject:button.subviews.firstObject];
        [trafficGlyphs addObject:glyph];
    }
    self.trafficButtons = trafficButtons;
    self.trafficDots = trafficDots;
    self.trafficGlyphs = trafficGlyphs;
    lightsView.buttons = trafficButtons;
    lightsView.accessibilityLabel = @"Window Controls";
    UITapGestureRecognizer *lightsTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(lightsCapsuleTapped)];
    // The capsule opens expanded (below), where the buttons
    // take their own taps; this recognizer only runs closed,
    // and even then must not delay or cancel the touch it
    // shares with the buttons and the long-press menu.
    lightsTap.enabled = NO;
    lightsTap.cancelsTouchesInView = NO;
    lightsTap.delaysTouchesBegan = NO;
    lightsTap.delaysTouchesEnded = NO;
    self.lightsTapGesture = lightsTap;
    [lightsView addGestureRecognizer:lightsTap];
    // A long press shows the window menu, as in zContainer; there
    // is no separate chevron button any more.
    [lightsView addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    [self.view addSubview:lightsView];
    [self.view bringSubviewToFront:self.resizeHandle];

    // A window first opens with the controls expanded, so they are
    // found, then they shrink to the small capsule on their own
    // after a few seconds — unless the user touches them or
    // anything else first. A window that opens maximized is no
    // different: expanded below the clock at first, then the small
    // capsule stays there, exactly as maximizing by hand leaves
    // it. Going through updateLightsVisibility also pins the drag
    // strip and the guest's top inset to the window's state.
    self.lightsExpanded = YES;
    lightsView.expanded = YES;
    for (UIButton *button in trafficButtons) {
        button.userInteractionEnabled = YES;
    }
    [self updateLightsVisibility];
    [self scheduleLightsAutoDismissAfter:LCControlsFirstOpenDuration];

    // The window grows in gently rather than appearing over a
    // black flash: its background is the system background (set
    // in setupDecoratedView, and on the scene view there), and a
    // window brought back from the dock or the home screen grows
    // out of the tapped icon (the dock's appearance animation).
    // A first launch has no icon rect to grow from here — the
    // launch path does not pass one — so it scales up in place.
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        self.view.alpha = 0;
        self.view.transform = CGAffineTransformMakeScale(0.92, 0.92);
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.view.alpha = 1;
            self.view.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            // However the entrance ended — interrupted by a
            // layout pass, a divider refresh, a bring-forward
            // — a window that just opened is visible: never
            // leave it at the entrance's alpha or scale.
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.isMinimizing) return;
            if (!strongSelf.view.hidden) {
                strongSelf.view.alpha = 1;
                strongSelf.view.transform = CGAffineTransformIdentity;
            }
        }];
    }
    // A window that just opened is on stage: in its host,
    // frontmost there (the host re-raises the split
    // divider above it), with a real frame. The host
    // itself is re-asserted above the desktop by
    // addRunningApp above; this covers the window's own
    // state, so no entrance or layout path can leave a
    // running guest invisible.
    self.view.hidden = NO;
    if (CGRectIsEmpty(self.view.frame)) {
        CGRect hostBounds = self.view.superview.bounds;
        self.view.frame = CGRectIsEmpty(hostBounds)
            ? CGRectMake(0, 0, 320, 423 + LCWindowTopStripHeight)
            : hostBounds;
    }
    [self.view.superview bringSubviewToFront:self.view];
    // Opening straight into a half completes the pair: the divider
    // between the halves shows from the start.
    [self refreshSplitDivider];

    return self;
}

- (void)dealloc {
    self.lightsTimerGeneration++;
    if (self.isListeningForGuestTouches) {
        self.isListeningForGuestTouches = NO;
        notify_cancel(self.guestTouchNotifyToken);
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // The capsule's place depends on the safe area and on whether
    // the window reaches the top of the screen, both of which
    // rotation changes.
    // A snapped window keeps to its half as the host view
    // changes size (rotation), unless it is mid-animation there.
    // Opening into a half is the exception: the launch path
    // centres the new window after creating it, and the entrance
    // animation is already running by then, so the frame goes
    // back into the half even mid-animation — the window grows
    // in its half instead of appearing centred and then snapping
    // over. The flag stays until the frame is seen out of place
    // (layout also runs during setup, before the centring), and
    // every way out of the half clears it.
    if (self.snapSlot != 0 && !self.isMaximized && !self.isMinimizing && !self.view.hidden
        && !CGRectIsEmpty(self.view.superview.bounds)
        && (self.isOpeningIntoSplitSlot || !self.view.layer.animationKeys.count)) {
        CGRect snapFrame = [self snapFrameForSlot:self.snapSlot];
        if (!CGRectEqualToRect(self.view.frame, snapFrame)) {
            self.view.frame = snapFrame;
            [self updateWindowCornerMask];
            self.isOpeningIntoSplitSlot = NO;
        }
    }
    // While a floating window drags, its frame changes on
    // every move and layout follows; the capsule's place
    // inside the window does not change with the drag, so
    // re-placing it per move is pure churn (and read as
    // stutter dragging toward a split). The drag's end
    // places it once.
    if (self.lightsView && !self.isDraggingFloatingWindow
        && !self.lightsView.layer.animationKeys.count
        && !self.view.layer.animationKeys.count) {
        [self layoutTrafficLightsAnimated:NO];
    }
    if (self.splitPickerVC) {
        CGRect pickerFrame = [self snapFrameForSlot:self.splitPickerSlot];
        if (!CGRectEqualToRect(self.splitPickerVC.view.frame, pickerFrame)) {
            self.splitPickerVC.view.frame = pickerFrame;
        }
    }
}

#pragma mark - Window menu

// The long-press menu on the capsule, as zContainer's screenshot:
// titled "App name (PID: n)", then full screen / the halves /
// small window as the current state calls for, copy PID, picture
// in picture, and the scale slider. Built fresh each time it
// opens, so the PID, the state and the scale are current.
- (NSArray<UIMenuElement *> *)windowMenuElements {
    if (!self.appSceneVC.isAppRunning) {
        UIAction *terminated = [UIAction actionWithTitle:NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", nil) image:nil identifier:nil handler:^(UIAction * _Nonnull action) {}];
        terminated.attributes = UIMenuElementAttributesDisabled;
        return @[terminated];
    }
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    if (!self.isMaximized) {
        [items addObject:[UIAction actionWithTitle:@"全屏" image:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"] identifier:nil handler:^(UIAction * _Nonnull action) {
            [weakSelf maximizeWindow];
        }]];
    }
    if (self.isMaximized || self.snapSlot != 0) {
        [items addObject:[UIAction actionWithTitle:@"小窗" image:[UIImage systemImageNamed:@"pip"] identifier:nil handler:^(UIAction * _Nonnull action) {
            [weakSelf restoreSmallWindow];
        }]];
    }
    // The halves: top/bottom in portrait, left/right in landscape.
    // Picking one puts this window there and offers the apps for
    // the other half.
    [items addObject:[UIAction actionWithTitle:@"上半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:1 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"下半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:2 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.copyPid".loc image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction * _Nonnull action) {
        UIPasteboard.generalPasteboard.string = @(weakSelf.appSceneVC.pid).stringValue;
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.enablePip".loc image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction * _Nonnull action) {
        AppSceneViewController *appSceneVC = weakSelf.appSceneVC;
        if ([PiPManager.shared isPiPWithVC:appSceneVC]) {
            [PiPManager.shared stopPiP];
        } else {
            [PiPManager.shared startPiPWithVC:appSceneVC];
        }
    }]];
    [items addObject:[UICustomViewMenuElement elementWithViewProvider:^UIView *(UICustomViewMenuElement *element) {
        NSString *title = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, weakSelf.scaleRatio];
        return [weakSelf scaleSliderViewWithTitle:title min:0.5 max:2.0 value:weakSelf.scaleRatio stepInterval:0.01];
    }]];
    return items;
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggestedActions) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return [UIMenu menuWithChildren:@[]];
        NSString *title = [NSString stringWithFormat:@"%@ (PID: %d)", strongSelf.title ?: @"", strongSelf.pid];
        return [UIMenu menuWithTitle:title children:[strongSelf windowMenuElements]];
    }];
}

/// The capsule lifts as itself while its menu is up.
- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configuration:(UIContextMenuConfiguration *)configuration highlightPreviewForItemWithIdentifier:(id<NSCopying>)identifier {
    UIView *capsule = interaction.view;
    UIPreviewParameters *parameters = [UIPreviewParameters new];
    parameters.visiblePath = [UIBezierPath bezierPathWithRoundedRect:capsule.bounds cornerRadius:capsule.bounds.size.height / 2];
    return [[UITargetedPreview alloc] initWithView:capsule parameters:parameters];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    // Using the menu is interacting with the controls: no timed
    // first-open collapse while it is up.
    [self cancelLightsAutoDismiss];
    self.lightsMenuUp = YES;
    [self raiseWindowForTouch];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    // Nothing to re-arm: expanded controls stay until something
    // else is touched, menu or no menu.
    self.lightsMenuUp = NO;
}

#pragma mark - Traffic-light capsule

// One traffic-light button: a solid dot with no glyph, centred in
// its slot by layoutTrafficLightsAnimated:.
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action {
    UIButton *button = [LCTrafficLightButton buttonWithType:UIButtonTypeCustom];
    // Load-bearing tint, as on the capsule itself: the button's
    // whole hit frame must claim its touches over the guest,
    // not just the dot drawn in its middle.
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
    dot.backgroundColor = color;
    dot.layer.cornerRadius = 3;
    dot.layer.cornerCurve = kCACornerCurveContinuous;
    dot.userInteractionEnabled = NO;
    [button addSubview:dot];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// A tap on an expanded control gives that colour's dot (and the glyph
// inside it) an iPad-style rubbery pop before the action runs, so red
// closing or yellow minimizing still shows the press.
- (void)trafficLightButtonTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficButtons.count) {
        index = [self.trafficButtons indexOfObject:sender];
    }
    if (index == NSNotFound) return;
    if (!self.lightsExpanded) return;
    // Ignore another tap while this one is popping and about to run.
    for (UIButton *button in self.trafficButtons) {
        button.userInteractionEnabled = NO;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [self performTrafficLightActionAtIndex:index];
        if (self.lightsExpanded) {
            for (UIButton *button in self.trafficButtons) {
                button.userInteractionEnabled = YES;
            }
        }
        return;
    }
    [self bounceTrafficLightAtIndex:index];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf performTrafficLightActionAtIndex:index];
        if (strongSelf.lightsExpanded) {
            for (UIButton *button in strongSelf.trafficButtons) {
                button.userInteractionEnabled = YES;
            }
        }
    });
}

- (void)bounceTrafficLightAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.trafficDots.count) return;
    UIView *dot = self.trafficDots[index];
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    // Swell quickly, overshoot smaller than rest, rebound past rest,
    // then settle: the q弹 feel of iPadOS's window controls.
    pop.values = @[@1.0, @1.34, @0.90, @1.08, @1.0];
    pop.keyTimes = @[@0.0, @0.26, @0.50, @0.74, @1.0];
    pop.duration = 0.42;
    pop.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]
    ];
    [dot.layer removeAnimationForKey:@"lcTrafficPop"];
    [dot.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
    if (index < (NSInteger)self.trafficGlyphs.count) {
        UIImageView *glyph = self.trafficGlyphs[index];
        if (!glyph.hidden) {
            [glyph.layer removeAnimationForKey:@"lcTrafficPop"];
            [glyph.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
        }
    }
}

- (void)performTrafficLightActionAtIndex:(NSInteger)index {
    if (index == 0) {
        [self closeWindow];
    } else if (index == 1) {
        [self minimizeWindow];
    } else if (index == 2) {
        [self maximizeWindow];
    }
}

// Places the capsule and lays its dots out for the closed or open
// state, with zContainer's phone metrics: open 80x32 at (12, 10);
// closed 41x22 at (21, 15) — zContainer's iPad closed x, a little
// further left than the phone metrics' 31.5, which sat too far
// in from a small window's corner. A window filling the screen
// or the top half of it keeps the capsule just below the clock:
// its top a few points under the status bar's height, rather
// than a whole status bar plus the floating offset down, so the
// expanded capsule clears the app's own top bar. There the
// closed capsule keeps zContainer's phone metric x=31.5
// (plus the leading safe area) instead of aligning with
// the clock (54pt read too far right on device), and the
// expanded capsule sits at x=17: zc's x=12 read too far
// left against the guest's content once expanded, so it
// steps 5pt right and 2pt down from the phone metrics —
// its centre y then matches the closed capsule's, so
// expanding morphs around the same height. The split
// halves use the same x; the bottom half's y is not
// stepped down (no status bar above it). The small
// window's own origin (12, 10) is untouched.
- (void)layoutTrafficLightsAnimated:(BOOL)animated {
    if (!self.lightsView) return;
    BOOL expanded = self.lightsExpanded;
    CGSize capsuleSize = expanded ? CGSizeMake(80, 32) : CGSizeMake(41, 22);
    CGPoint origin = expanded ? CGPointMake(12, 10) : CGPointMake(21, 15);
    BOOL fillsArea = self.isMaximized || self.snapSlot != 0;
    CGFloat statusBarClearance = 0;
    if (fillsArea) {
        CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
        UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
        // Full screen and both split halves: expanded
        // x=17, closed x=31.5 (zc's phone metric),
        // clear of the leading safe area. A maximized
        // window counts wherever its frame's top sits
        // — the safe-area inset can hold it below 1.
        origin.x = (expanded ? 17 : 31.5) + self.view.safeAreaInsets.left;
        if (windowTop < 1 && statusBar && !statusBar.isStatusBarHidden) {
            // Full screen / top half: expanded top =
            // status-bar height - 12, closed = height
            // - 7, just under the clock without
            // touching it. The expanded capsule's
            // centre (height + 4) then matches the
            // closed one's, so the morph grows around
            // one height. The drag strip keeps its
            // old clearance so its touch band does
            // not slide up under the status bar.
            CGFloat stripTop = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 8 : 1);
            statusBarClearance = MAX(stripTop - origin.y, 0);
            origin.y = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 12 : 7);
        } else if (self.snapSlot != 0 && windowTop >= 1) {
            // Bottom half of a split: no status bar
            // above it, so lift the capsule 4pt
            // toward the divider instead. A floating
            // small window keeps its origin untouched.
            origin.y -= 4;
        }
    }
    CGFloat dotSide = expanded ? 18 : 6;
    CGFloat pitch = expanded ? 24 : 10.25;
    CGFloat inset = expanded ? 7 : 7.25;
    // Built once: this runs on layout passes, and three
    // fresh colours plus an array per pass was pure churn.
    static NSArray<UIColor *> *expandedColors;
    static NSArray<UIColor *> *closedColors;
    static dispatch_once_t colorsOnce;
    dispatch_once(&colorsOnce, ^{
        expandedColors = @[
            [UIColor colorWithRed:1.000 green:0.045 blue:0.096 alpha:1],
            [UIColor colorWithRed:1.000 green:0.790 blue:0.000 alpha:1],
            [UIColor colorWithRed:0.000 green:0.794 blue:0.281 alpha:1],
        ];
        closedColors = @[
            [UIColor colorWithRed:0.878 green:0.451 blue:0.400 alpha:1],
            [UIColor colorWithRed:0.933 green:0.761 blue:0.380 alpha:1],
            [UIColor colorWithRed:0.478 green:0.765 blue:0.380 alpha:1],
        ];
    });
    NSArray<UIColor *> *colors = expanded ? expandedColors : closedColors;
    // The drag strip runs the window's whole top edge under the
    // capsule, full screen nowhere.
    // In the top half the strip sits below the status bar with
    // the capsule, where a finger can actually reach it; the
    // guest's top inset covers both.
    CGRect topStripFrame = CGRectMake(0, statusBarClearance, self.view.bounds.size.width, LCWindowTopStripHeight);
    CGRect capsuleFrame = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
    // Nothing the capsule or the strip depends on has
    // changed since the last layout — same state, same
    // frames, same glass: writing the same frames, colours
    // and corner radius again only invalidated layout and
    // the glass's backdrop. A capsule spring already
    // running toward this frame is left to finish, too:
    // its model frame already stands here.
    if (self.hasLaidOutLights && self.lastLightsLayoutExpanded == expanded
        && CGRectEqualToRect(self.lightsView.frame, capsuleFrame)
        && CGRectEqualToRect(self.lightsGlassView.frame, self.lightsView.bounds)
        && self.lightsGlassView.alpha == (expanded ? 1 : 0.85)
        && (!self.topStripView
            || (CGRectEqualToRect(self.topStripView.frame, topStripFrame)
                && self.topStripView.hidden == self.isMaximized))) {
        return;
    }
    self.hasLaidOutLights = YES;
    self.lastLightsLayoutExpanded = expanded;
    if (self.topStripView) {
        self.topStripView.frame = topStripFrame;
        self.topStripView.hidden = self.isMaximized;
    }
    void (^changes)(void) = ^{
        self.lightsView.frame = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
        self.lightsGlassView.frame = self.lightsView.bounds;
        self.lightsGlassView.alpha = expanded ? 1 : 0.85;
        if (@available(iOS 26.0, *)) {
            // The capsule corner configuration set at creation
            // follows the frame on its own.
        } else {
            self.lightsGlassView.layer.cornerRadius = capsuleSize.height / 2;
        }
        for (NSInteger index = 0; index < (NSInteger)self.trafficButtons.count; index++) {
            UIButton *button = self.trafficButtons[index];
            UIView *dot = self.trafficDots[index];
            CGFloat dotX = inset + index * pitch;
            if (expanded) {
                // A 32x44 hit frame centred on each 18pt dot —
                // wider than the 24pt pitch, so neighbours
                // overlap and the capsule's nearest-centre hit
                // test splits them, and taller than the capsule,
                // so a finger a little high or low is still on
                // the button. The dot stays where it was drawn.
                CGFloat centerX = dotX + dotSide / 2;
                button.frame = CGRectMake(centerX - LCLightsButtonHitSize.width / 2,
                                          (capsuleSize.height - LCLightsButtonHitSize.height) / 2,
                                          LCLightsButtonHitSize.width, LCLightsButtonHitSize.height);
                dot.frame = CGRectMake((LCLightsButtonHitSize.width - dotSide) / 2,
                                       (LCLightsButtonHitSize.height - dotSide) / 2, dotSide, dotSide);
            } else {
                button.frame = CGRectMake(dotX, (capsuleSize.height - dotSide) / 2, dotSide, dotSide);
                dot.frame = button.bounds;
            }
            dot.backgroundColor = colors[index];
            dot.layer.cornerRadius = dotSide / 2;
            if (index < (NSInteger)self.trafficGlyphs.count) {
                UIImageView *glyph = self.trafficGlyphs[index];
                if (expanded) {
                    CGFloat glyphSide = 9.5;
                    glyph.hidden = NO;
                    glyph.alpha = 0.78;
                    glyph.frame = CGRectMake(CGRectGetMidX(dot.frame) - glyphSide / 2,
                                             CGRectGetMidY(dot.frame) - glyphSide / 2,
                                             glyphSide, glyphSide);
                } else {
                    glyph.alpha = 0;
                    glyph.hidden = YES;
                }
            }
        }
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        changes();
        return;
    }
    // zContainer's capsule spring: 0.45s, damping 0.82.
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:nil];
}

- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (self.lightsExpanded == expanded) return;
    self.lightsExpanded = expanded;
    self.lightsView.expanded = expanded;
    self.lightsTapGesture.enabled = !expanded;
    for (UIButton *button in self.trafficButtons) {
        button.userInteractionEnabled = expanded;
    }
    self.lastLightsTransitionTime = NSDate.timeIntervalSinceReferenceDate;
    [self layoutTrafficLightsAnimated:animated];
}

- (void)lightsCapsuleTapped {
    // Only the closed capsule takes this tap (open, the buttons
    // take theirs, and the nearest-button hit test routes taps
    // near the capsule to a button). Expanding by hand cancels
    // the first-open timer: it stays open until something else
    // is touched or a button runs.
    [self raiseWindowForTouch];
    if (!self.lightsExpanded) {
        [self cancelLightsAutoDismiss];
        [self setLightsExpanded:YES animated:YES];
    }
}

/// The capsule always shows — over a small or split window, and
/// full screen as the small capsule below the clock. The drag
/// strip and the guest's top inset follow the window's state:
/// both are there whenever the window is not full screen, so the
/// app keeps the strip clear and the capsule floats in the clear
/// space; full screen there is no strip and the capsule alone
/// floats over the app's top-left, below the time.
- (void)updateLightsVisibility {
    if (self.isStashed) {
        // Tucked into a side: the handle covers the sliver the controls
        // would sit on; they come back with the window.
        if (self.topStripView) {
            self.topStripView.hidden = YES;
        }
        self.lightsView.hidden = YES;
        self.resizeHandle.alpha = 0;
        if (self.stashTab && self.stashTab.superview == self.view) {
            [self.view bringSubviewToFront:self.stashTab];
        }
        return;
    }
    if (self.topStripView) {
        self.topStripView.hidden = self.isMaximized;
        [self.view bringSubviewToFront:self.topStripView];
    }
    if (self.appSceneVC) {
        // Only a floating window adds the drag strip to the
        // guest's safe area. In a half, the guest already keeps
        // clear of the status bar the half covers (see
        // applyWindowedInsetsToSettings:), and adding the strip
        // on top pushed the top half's content a strip's height
        // too far down, as zContainer's phone split has it.
        BOOL addsStrip = !self.isMaximized && self.snapSlot == 0;
        UIEdgeInsets insets = UIEdgeInsetsMake(addsStrip ? LCWindowTopStripHeight : 0, 0, 0, 0);
        if (!UIEdgeInsetsEqualToEdgeInsets(self.appSceneVC.additionalSafeAreaInsets, insets)) {
            self.appSceneVC.additionalSafeAreaInsets = insets;
        }
    }
    // The tap-outside scrim, while up, stays over the strip (its
    // tap collapses the dock instead of dragging the window) and
    // under the controls.
    if (self.tapOutsideScrim) {
        [self.view bringSubviewToFront:self.tapOutsideScrim];
    }
    if (!self.lightsView) return;
    self.lightsView.hidden = NO;
    self.lightsView.alpha = 1;
    [self.view bringSubviewToFront:self.lightsView];
    [self.view bringSubviewToFront:self.resizeHandle];
    [self layoutTrafficLightsAnimated:NO];
}

/// Brings the window to the front for a touch on it, keeping the
/// split divider above both halves.
- (void)raiseWindowForTouch {
    if (self.view.hidden || !self.view.superview) return;
    [self.view.superview bringSubviewToFront:self.view];
    [self refreshSplitDivider];
}

/// Asks the host view to show, hide or reposition the divider
/// between the snapped windows.
- (void)refreshSplitDivider {
    UIView *hostView = self.view.superview;
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDivider];
    }
}

/// Something else was touched: expanded controls shrink back to
/// the small capsule, full screen included — the small capsule
/// itself never hides.
- (void)dismissLights {
    [self cancelLightsAutoDismiss];
    if (self.lightsExpanded) {
        [self setLightsExpanded:NO animated:YES];
    }
}

- (void)scheduleLightsAutoDismissAfter:(NSTimeInterval)duration {
    NSUInteger generation = ++self.lightsTimerGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.lightsTimerGeneration) return;
        if (strongSelf.view.hidden) return;
        // Only the first-open expansion is timed, full screen
        // included. Controls opened by hand never shrink on a
        // timer (opening them cancels the pending one).
        if (strongSelf.lightsExpanded) {
            [strongSelf setLightsExpanded:NO animated:YES];
        }
    });
}

- (void)cancelLightsAutoDismiss {
    self.lightsTimerGeneration++;
}

/// Listens for the guest app's touch notification (see the prefix
/// above). A touch inside the app is the one touch the host can
/// never see itself: it goes straight to the guest's scene, past
/// the host view, its hit test and any window-level gesture. The
/// guest posting this is what lets expanded controls collapse
/// when the app itself is touched, with the touch reaching the
/// app untouched.
- (void)listenForGuestTouches {
    if (!self.dataUUID.length) return;
    NSString *name = [NSString stringWithFormat:@"%s%@", LCWindowTouchedNotificationPrefix, self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
        [weakSelf guestAppWasTouched];
    });
    if (status == NOTIFY_STATUS_OK) {
        self.guestTouchNotifyToken = token;
        self.isListeningForGuestTouches = YES;
    }
}

/// The guest app was touched: its window comes to the front and
/// every window's expanded controls shrink back to the small
/// capsule, since something else was touched for them. The touch
/// itself already reached the app; nothing here consumes or moves
/// it.
- (void)guestAppWasTouched {
    if (self.view.hidden || self.view.alpha < 0.1) return;
    // The touch that just expanded the capsule may also reach
    // the guest under it; it must not shrink it again in the
    // same instant.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    for (UIView *subview in self.view.superview.subviews) {
        DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class] && other != self && !other.lightsMenuUp) {
            [other dismissLights];
        }
    }
    if (!self.lightsMenuUp) {
        [self dismissLights];
    }
    [self raiseWindowForTouch];
}

/// A touch anywhere else, reported by the host view's hit test and
/// by its window-level touch observer (which sees the desktop, the
/// dock and other windows, and consumes nothing). Expanded
/// controls shrink back to the small capsule, full screen
/// included; the small capsule itself stays. Touches inside the
/// guest app arrive through guestAppWasTouched instead.
- (void)hostViewDidReceiveTouchAtPoint:(CGPoint)point isFrontmost:(BOOL)isFrontmost {
    if (self.view.hidden || self.view.alpha < 0.1 || !self.lightsView || self.lightsMenuUp) return;
    if (!self.lightsExpanded) return;
    // One touch can be hit-tested more than once; the transition
    // it just caused must not be undone by its own second look.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    CGRect capsuleRect = [hostView convertRect:self.lightsView.frame fromView:self.view];
    // The capsule's whole hit ground, slop included: a touch
    // the capsule is about to route to a button must not shrink
    // the controls on its way down.
    CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsuleRect) - LCLightsExpandedSlopX,
                                      CGRectGetMinY(capsuleRect) - LCLightsExpandedSlopY,
                                      CGRectGetWidth(capsuleRect) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                      CGRectGetHeight(capsuleRect) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
    if (!self.lightsView.hidden && CGRectContainsPoint(capsuleGround, point)) {
        return;
    }
    [self setLightsExpanded:NO animated:YES];
    [self cancelLightsAutoDismiss];
}

/// A status bar tap never reaches this window as a touch —
/// the system intercepts the whole status bar band, which
/// the capsule overlaps (its top sits a few points inside
/// the band, just under the clock). So the tap is sorted
/// out here. Full screen, or in the first half of a split
/// (the top half in portrait, the left in landscape), the
/// band's clock stretch — x up to the leading safe area
/// plus 119 — toggles the capsule and nothing else: the
/// expanded controls shrink, the small capsule expands,
/// the tap is consumed, and it never maximizes and never
/// scrolls the guest. That is the whole of the clock's
/// job; the buttons keep their precise ground below the
/// band (and in it, when the tap carries a y — see below).
/// Past the clock stretch the tap is not ours at all: it
/// forwards to the guest as scroll-to-top, as in a plain
/// full-screen app, neither expanding nor shrinking.
///
/// Telling a tap on a button's sliver inside the band from
/// a tap on the clock above it needs the tap's y: the two
/// share their x stretch. The action is known to carry
/// xPosition (the private key the old tap-the-clock reveal
/// read); a yPosition, if the system sends one, is read
/// the same guarded way. The x is required — without it
/// nothing is claimed and the guest scrolls. The y is
/// optional: with one, a tap inside the capsule's ground
/// (its frame, horizontal slop included — 16 left and 22
/// right expanded, 12 closed) runs the nearest button or
/// expands the small capsule, exactly as the same tap a
/// few points lower would; without one, or outside that
/// ground, the clock-stretch rule above decides by x
/// alone. Guessing a button from x alone is what once ran
/// the green button for a clock tap, so x alone only ever
/// toggles the capsule.
- (BOOL)handleStatusBarTapAction:(UIAction *)action {
    if (self.view.hidden || !self.lightsView) return NO;
    // While the capsule's menu is up a band tap is neither
    // the guest's scroll-to-top nor an outside tap shrinking
    // the controls under the menu; it is simply swallowed, as
    // before.
    if (self.lightsMenuUp) return YES;
    // Only a capsule standing under the clock owns the band:
    // full screen, or the first half of a split. For any
    // other window — floating, or the second half — the band
    // is simply outside its capsule, so expanded controls
    // shrink for the tap as they do for any outside touch
    // below the band, and the guest does not scroll.
    if (!self.isMaximized && self.snapSlot != 1) {
        if (!self.lightsExpanded) return NO;
        [self dismissLights];
        return YES;
    }
    CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
    UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
    if (windowTop >= 1 || !statusBar || statusBar.isStatusBarHidden) return NO;
    NSNumber *tapX = nil;
    NSNumber *tapY = nil;
    @try {
        id value = [action valueForKey:@"xPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapX = value;
    } @catch (NSException *exception) {
    }
    @try {
        id value = [action valueForKey:@"yPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapY = value;
    } @catch (NSException *exception) {
    }
    // No x, no claim: there is nothing to sort the tap by,
    // and it belongs to the guest.
    if (!tapX) return NO;
    if (tapY) {
        CGRect capsule = [self.view convertRect:self.lightsView.frame toView:nil];
        // The capsule's own frame vertically — the clock sits
        // above it — with the same horizontal slop its hit
        // test allows below the band: 16 left / 22 right
        // expanded, 12 closed.
        CGFloat slopLeft = self.lightsExpanded ? LCLightsExpandedSlopX : 12;
        CGFloat slopRight = self.lightsExpanded ? LCLightsExpandedSlopRight : 12;
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsule) - slopLeft, CGRectGetMinY(capsule),
                                          CGRectGetWidth(capsule) + slopLeft + slopRight, CGRectGetHeight(capsule));
        if (CGRectContainsPoint(capsuleGround, CGPointMake(tapX.doubleValue, tapY.doubleValue))) {
            if (!self.lightsExpanded) {
                [self lightsCapsuleTapped];
                return YES;
            }
            // Expanded: the nearest button by centre x, as the
            // capsule's hit test splits them below the band. The
            // buttons' own actions run, so close / minimize / full
            // screen behave exactly as a tap on the dot itself.
            [self raiseWindowForTouch];
            UIButton *nearest = nil;
            CGFloat nearestDistance = CGFLOAT_MAX;
            for (UIButton *button in self.trafficButtons) {
                CGFloat centerX = [self.lightsView convertPoint:button.center toView:nil].x;
                CGFloat distance = fabs(tapX.doubleValue - centerX);
                if (distance < nearestDistance) {
                    nearestDistance = distance;
                    nearest = button;
                }
            }
            if (nearest) {
                [nearest sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
        }
    }
    // The clock stretch toggles the capsule only — expanded
    // shrinks, closed expands — consumed either way, never
    // a maximize and never forwarded. Past it, the guest's
    // scroll-to-top, untouched.
    CGFloat safeLeft = self.view.window ? self.view.window.safeAreaInsets.left : self.view.safeAreaInsets.left;
    if (tapX.doubleValue <= safeLeft + 119) {
        if (self.lightsExpanded) {
            [self dismissLights];
        } else {
            [self lightsCapsuleTapped];
        }
        return YES;
    }
    return NO;
}

#pragma mark - Floating frame clamping

/// A floating window's frame kept wholly inside the host:
/// size clamped to 50...host, origin clamped so no edge
/// leaves the screen. Every path that places or remembers
/// a floating frame passes through here, so no restore,
/// rotation or settings sync can park a window half off
/// screen (the old placement allowed most of the width
/// out of bounds). A frame with non-finite parts falls
/// back to the window's current frame, then to a default
/// small window; an empty host (mid-rotation) returns the
/// frame untouched for the next layout to settle.
- (CGRect)lc_clampedFloatingFrame:(CGRect)frame {
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)
        || CGRectIsEmpty(frame)) {
        frame = self.view.frame;
    }
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)
        || CGRectIsEmpty(frame)) {
        frame = CGRectMake(0, 0, 320, 423 + LCWindowTopStripHeight);
    }
    if (CGRectIsEmpty(host)) return frame;
    frame.size.width = MIN(MAX(50, frame.size.width), host.size.width);
    frame.size.height = MIN(MAX(50, frame.size.height), host.size.height);
    frame.origin.x = MAX(host.origin.x, MIN(frame.origin.x, CGRectGetMaxX(host) - frame.size.width));
    frame.origin.y = MAX(host.origin.y, MIN(frame.origin.y, CGRectGetMaxY(host) - frame.size.height));
    return frame;
}

/// The remembered floating frame, as travel ratios: origin
/// as the fraction of the distance the window can actually
/// travel inside the host (host minus window size), so 0
/// is flush leading/top and 1 flush trailing/bottom at
/// any host size. The old origin-over-host-size ratio
/// drifted on rotation and could restore off screen.
- (CGRect)lc_originalFrameForFloatingFrame:(CGRect)frame {
    CGRect clamped = [self lc_clampedFloatingFrame:frame];
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (CGRectIsEmpty(host)) {
        return CGRectMake(0, 0, clamped.size.width, clamped.size.height);
    }
    CGFloat travelX = host.size.width - clamped.size.width;
    CGFloat travelY = host.size.height - clamped.size.height;
    CGFloat ratioX = travelX > 0 ? (clamped.origin.x - host.origin.x) / travelX : 0;
    CGFloat ratioY = travelY > 0 ? (clamped.origin.y - host.origin.y) / travelY : 0;
    return CGRectMake(MAX(0, MIN(1, ratioX)), MAX(0, MIN(1, ratioY)),
                      clamped.size.width, clamped.size.height);
}

/// The floating frame the remembered ratios restore to in
/// the host as it is now, clamped wholly on screen.
- (CGRect)lc_floatingFrameFromOriginalFrame {
    if (CGRectIsEmpty(self.originalFrame)) {
        return [self lc_clampedFloatingFrame:self.view.frame];
    }
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (CGRectIsEmpty(host)) {
        return [self lc_clampedFloatingFrame:CGRectMake(0, 0, self.originalFrame.size.width, self.originalFrame.size.height)];
    }
    CGSize size = CGSizeMake(MIN(MAX(50, self.originalFrame.size.width), host.size.width),
                             MIN(MAX(50, self.originalFrame.size.height), host.size.height));
    CGFloat travelX = host.size.width - size.width;
    CGFloat travelY = host.size.height - size.height;
    CGRect frame = CGRectMake(host.origin.x + MAX(0, MIN(1, self.originalFrame.origin.x)) * travelX,
                              host.origin.y + MAX(0, MIN(1, self.originalFrame.origin.y)) * travelY,
                              size.width, size.height);
    return [self lc_clampedFloatingFrame:frame];
}

/// Where 小窗 returns to is always a clamped frame: the
/// empty sentinel (no remembered frame) passes through,
/// anything else is kept wholly on screen at the moment
/// it is remembered, whichever path remembered it.
- (void)setFrameBeforeSnap:(CGRect)frame {
    _frameBeforeSnap = CGRectIsEmpty(frame) ? frame : [self lc_clampedFloatingFrame:frame];
}

#pragma mark - Window setup

- (void)setupDecoratedView {
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
    // The small window as measured in zContainer on a
    // 402x874 phone: 320x467 — the 423 of guest under the
    // 44 drag strip — sitting a little left of and above
    // centre, its top at 192.7. Landscape transposes the
    // same numbers. Only this first default frame (and the
    // restore fallback) carries the offset; a window the
    // user has moved keeps its own place.
    CGRect frame = CGRectMake(0, 0, isLandscape ? 423 : 320, (isLandscape ? 320 : 423) + LCWindowTopStripHeight);
    CGPoint rootViewCenter = self.view.superview.center;
    frame.origin = CGPointMake(rootViewCenter.x - frame.size.width / 2, rootViewCenter.y - frame.size.height / 2);
    if (!isLandscape) {
        frame.origin.x -= 2.7;
        frame.origin.y -= 10.8;
    }

    if (_isMaximized) {
        // Remember where the small window would sit, as
        // travel ratios (see lc_originalFrameForFloatingFrame:).
        self.originalFrame = [self lc_originalFrameForFloatingFrame:frame];
        // Fill the screen now, not whenever the scene settings
        // next sync: a window that opens maximized must be in
        // its final frame from the start, so the capsule's place
        // below the clock is right immediately, exactly as after
        // maximizing a small window by hand.
        CGRect hostBounds = self.view.superview.bounds;
        self.view.frame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
    } else if (self.snapSlot != 0) {
        // Opening into a half of a split screen: the small window
        // it would have been is where 小窗 returns to.
        self.frameBeforeSnap = frame;
        self.view.frame = [self snapFrameForSlot:self.snapSlot];
    } else {
        self.view.frame = [self lc_clampedFloatingFrame:frame];
    }

    self.view.axis = UILayoutConstraintAxisVertical;
    // The system background, never black: while the guest scene
    // is still rendering its first frame, the window shows this
    // instead of a black flash.
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.view.layer.cornerRadius = _isMaximized ? 0 : LCWindowCornerRadius;
    self.view.layer.cornerCurve = kCACornerCurveContinuous;
    self.view.layer.masksToBounds = YES;
    [self updateWindowCornerMask];

    // No arranged content view: the guest scene is pinned
    // to the window's edges by constraints below and the
    // controls are frame-placed overlays, so the clear
    // full-window views that used to sit under them drew
    // nothing and only joined every layout pass.

    // Resize handle (idea stolen from Notes debugging window).
    // Hidden full screen and in a half, where the frame is the
    // screen's or the split's to decide. A zero-duration long
    // press drives it, not a pan: a pan only begins after the
    // finger has already travelled its recognition threshold,
    // so the corner sat still and then jumped by that much,
    // while this begins on touch-down and every move applies
    // its own delta, 1:1 from the first point. The touch is
    // the handle's alone — it hit-tests above the guest scene
    // and the drag strip, and exclusiveTouch keeps a second
    // finger from joining in — so nothing else competes for
    // the drag once it lands in the grab area.
    UILongPressGestureRecognizer *resizeGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(resizeWindow:)];
    resizeGesture.minimumPressDuration = 0;
    resizeGesture.numberOfTouchesRequired = 1;
    resizeGesture.allowableMovement = CGFLOAT_MAX;
    resizeGesture.cancelsTouchesInView = YES;
    resizeGesture.delaysTouchesBegan = NO;
    resizeGesture.delaysTouchesEnded = NO;
    self.resizeHandle = [[ResizeHandleView alloc] initWithFrame:CGRectMake(self.view.frame.size.width - LCResizeHandleSize, self.view.frame.size.height - LCResizeHandleSize, LCResizeHandleSize, LCResizeHandleSize)];
    self.resizeHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    self.resizeHandle.alpha = (_isMaximized || self.snapSlot != 0) ? 0.0 : 1.0;
    self.resizeHandle.exclusiveTouch = YES;
    [self.resizeHandle addGestureRecognizer:resizeGesture];
    [self.view addSubview:self.resizeHandle];
    ((LCWindowView *)self.view).resizeHandle = self.resizeHandle;

    self.view.layer.borderWidth = _isMaximized ? 0.0 : 1.0;
    self.view.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.18].CGColor;

    [self addChildViewController:_appSceneVC];
    [self.view insertSubview:_appSceneVC.view atIndex:0];
    _appSceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    _appSceneVC.view.backgroundColor = UIColor.systemBackgroundColor;

    // The drag strip: a transparent view over the content's whole
    // top edge, above the guest scene and below the capsule (added
    // after setup) and the resize handle. It shows the app through
    // it — the guest is told to keep this strip clear, so its own
    // top UI sits below it — and takes the touches that drag the
    // window, which a gesture on the window itself never sees
    // because scene touches go straight to the guest. The faintest
    // tint, not fully clear: fully clear views do not claim touches
    // in this window stack (see the tap-outside scrim). Touches
    // below the strip are the app's, untouched. Full screen the
    // strip hides and the app has its whole top edge.
    UIView *topStrip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, LCWindowTopStripHeight)];
    topStrip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
    topStrip.hidden = _isMaximized;
    UIPanGestureRecognizer *moveGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
    moveGesture.minimumNumberOfTouches = 1;
    moveGesture.maximumNumberOfTouches = 1;
    [topStrip addGestureRecognizer:moveGesture];
    [self.view addSubview:topStrip];
    self.topStripView = topStrip;
    [self.view bringSubviewToFront:self.resizeHandle];

    [self updateVerticalConstraintsAnimated:NO];
    [NSLayoutConstraint activateConstraints:@[
        [_appSceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_appSceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];

    [self updateOriginalFrame];

}

/// Which corners round: all of them on a floating window, only
/// the ones facing the divider in a half (the outer corners run
/// off the screen, which rounds them itself), none full screen.
/// This is also where the guest scene's corners are synced to
/// the window's: the scene is told the same per-corner radii
/// (28 where a corner rounds, 0 where it does not) and its
/// views clip to the same masked corners, so growing the
/// window does not leave black corners where the guest still
/// drew square ones. Every state change — snap, restore,
/// maximize either way, drag out of a half, swap, promote —
/// passes through here, inside its animation where it has
/// one, so the layers animate with the window.
- (void)updateWindowCornerMask {
    CACornerMask all = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    CACornerMask maskedCorners;
    if (self.isMaximized || self.snapSlot == 0) {
        maskedCorners = all;
    } else {
        UIView *hostView = self.view.superview;
        BOOL stacksVertically = !hostView || hostView.bounds.size.height >= hostView.bounds.size.width;
        BOOL isFirst = self.snapSlot == 1;
        if (stacksVertically) {
            maskedCorners = isFirst
                ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
                : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
        } else {
            maskedCorners = isFirst
                ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
                : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
        }
    }
    CGFloat radius = self.isMaximized ? 0 : LCWindowCornerRadius;
    self.view.layer.maskedCorners = maskedCorners;
    // The host's own radius is set by the state changes
    // themselves, inside their animations; it is not reset
    // here, so an entrance animation growing the window
    // out of an icon keeps the radius it is animating.
    // Masks-to-bounds is re-asserted: the exit path turns
    // it off, and no window may come back without it.
    self.view.layer.masksToBounds = YES;
    [self.appSceneVC setSceneCornerRadiiTopLeft:(maskedCorners & kCALayerMinXMinYCorner) ? radius : 0
                                     bottomLeft:(maskedCorners & kCALayerMinXMaxYCorner) ? radius : 0
                                    bottomRight:(maskedCorners & kCALayerMaxXMaxYCorner) ? radius : 0
                                       topRight:(maskedCorners & kCALayerMaxXMinYCorner) ? radius : 0
                                  maskedCorners:maskedCorners
                            layerCornerRadius:radius];
}

// Stolen from UIKitester
- (UIView *)scaleSliderViewWithTitle:(NSString *)title min:(CGFloat)minValue max:(CGFloat)maxValue value:(CGFloat)initialValue stepInterval:(CGFloat)step {
    UIView *containerView = [[UIView alloc] init];
    containerView.translatesAutoresizingMaskIntoConstraints = NO;
    containerView.exclusiveTouch = YES;

    UIStackView *stackView = [[UIStackView alloc] init];
    stackView.axis = UILayoutConstraintAxisVertical;
    stackView.spacing = 0.0;
    stackView.translatesAutoresizingMaskIntoConstraints = NO;
    [containerView addSubview:stackView];

    [NSLayoutConstraint activateConstraints:@[
        [stackView.topAnchor constraintEqualToAnchor:containerView.topAnchor constant:10.0],
        [stackView.bottomAnchor constraintEqualToAnchor:containerView.bottomAnchor constant:-8.0],
        [stackView.leadingAnchor constraintEqualToAnchor:containerView.leadingAnchor constant:16.0],
        [stackView.trailingAnchor constraintEqualToAnchor:containerView.trailingAnchor constant:-16.0]
    ]];

    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.tag = 1;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [UIFont boldSystemFontOfSize:12.0];
    [stackView addArrangedSubview:label];

    _UIPrototypingMenuSlider *slider = [[_UIPrototypingMenuSlider alloc] init];
    slider.minimumValue = minValue;
    slider.maximumValue = maxValue;
    slider.value = initialValue;
    slider.stepSize = step;

    NSLayoutConstraint *sliderHeight = [slider.heightAnchor constraintEqualToConstant:40.0];
    sliderHeight.active = YES;

    [stackView addArrangedSubview:slider];

    [slider addTarget:self action:@selector(scaleSliderChanged:) forControlEvents:UIControlEventValueChanged];

    return containerView;
}

- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider {
    self.scaleRatio = slider.value;
    self.appSceneVC.scaleRatio = _scaleRatio;
    // The menu shows the scale as it changes, as in the screenshot.
    UILabel *label = (UILabel *)[slider.superview viewWithTag:1];
    if ([label isKindOfClass:UILabel.class]) {
        label.text = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, slider.value];
    }
    if (self.appSceneVC.usesHostingControllerAPI) {
        self.appSceneVC.contentView.transform = CGAffineTransformMakeScale(_scaleRatio, _scaleRatio);
    } else {
        self.appSceneVC.contentView.layer.sublayerTransform = CATransform3DMakeScale(_scaleRatio, _scaleRatio, 1.0);
    }
    __weak typeof(self) weakSelf = self;
    [self.appSceneVC updateFrameWithSettingsBlock:^(UIMutableApplicationSceneSettings *settings) {
        if (weakSelf.isMaximized) {
            [weakSelf updateMaximizedSafeAreaWithSettings:settings];
        } else {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }
    }];
}

#pragma mark - Split screen

+ (CGFloat)splitRatio {
    return LCSplitRatio;
}

+ (CGFloat)splitGap {
    return LCSplitGap;
}

/// The visible window filling `slot` in `hostView`, if any. A
/// maximized window keeps its slot for the way back but does not
/// fill the half meanwhile.
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded {
    for (UIView *subview in hostView.subviews) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class]
            && other != excluded && !other.isMaximized && other.snapSlot == slot) {
            return other;
        }
    }
    return nil;
}

- (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot {
    return [DecoratedAppSceneViewController windowInSnapSlot:slot hostView:self.view.superview excluding:self];
}

/// Split-screen linkage: this window is leaving its half — it
/// closed, minimized, shrank to a small window or was dragged
/// out — so the window in the other half takes the whole screen
/// instead of staying in its half over the desktop. With
/// `canReturn`, the partner remembers whose leaving promoted it,
/// so this window coming back or snapping again restores the
/// pair; a close is final and leaves it plain full screen. A
/// partner already full screen, minimized or absent needs
/// nothing.
- (void)promoteSplitPartnerToFullScreenCanReturn:(BOOL)canReturn {
    if (self.snapSlot == 0 || self.suppressSplitLinkage) return;
    DecoratedAppSceneViewController *partner = [self windowInSnapSlot:3 - self.snapSlot];
    if (!partner) return;
    partner.splitLinkagePartnerUUID = canReturn ? self.dataUUID : nil;
    [partner maximizeWindow];
    // Plain full screen from here: the half it came from is the
    // pair's to restore through the marker above, not a slot it
    // still claims (the divider and the picker must not treat
    // the other half as filled meanwhile). frameBeforeSnap
    // survives, so 小窗 still returns it to its small window.
    partner.snapSlot = 0;
    [partner updateWindowCornerMask];
    [partner refreshSplitDivider];
}

/// The full-screen window this window's leaving promoted, if it
/// is still up.
- (DecoratedAppSceneViewController *)splitLinkagePartnerWindow {
    if (!self.dataUUID.length) return nil;
    for (UIView *subview in self.view.superview.subviews) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class]
            && other != self && other.isMaximized
            && [other.splitLinkagePartnerUUID isEqualToString:self.dataUUID]) {
            return other;
        }
    }
    return nil;
}

/// Puts the promoted partner back into `slot`, completing the
/// pair again. Returns whether there was one to restore.
- (BOOL)restoreSplitLinkagePartnerToSlot:(NSInteger)slot {
    DecoratedAppSceneViewController *partner = [self splitLinkagePartnerWindow];
    if (!partner || (slot != 1 && slot != 2)) return NO;
    partner.splitLinkagePartnerUUID = nil;
    partner.snapSlot = slot;
    // Toggling out of full screen lands in the half just set,
    // with the capsule showing again.
    [partner maximizeWindow];
    [partner refreshSplitDivider];
    return YES;
}

/// Drops every promotion marker naming `partnerUUID`: that
/// window is gone, so nothing may pull a full-screen window
/// back into a half for it later.
- (void)clearSplitLinkageMarkersForPartnerUUID:(NSString *)partnerUUID {
    if (!partnerUUID.length) return;
    for (UIView *subview in self.view.superview.subviews) {
        DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class]
            && [other.splitLinkagePartnerUUID isEqualToString:partnerUUID]) {
            other.splitLinkagePartnerUUID = nil;
        }
    }
}

/// Coming back from the dock into a half whose partner took the
/// whole screen when this window minimized: the partner returns
/// to its half and the pair is whole again.
- (void)prepareToReturnToStage {
    // Before the entrance animation grows the window back
    // in: the exit path turns masks-to-bounds off, and a
    // window returning with it still off shows square,
    // unclipped corners while it grows.
    self.view.layer.masksToBounds = YES;
    if (self.snapSlot == 0) return;
    [self restoreSplitLinkagePartnerToSlot:3 - self.snapSlot];
    // This window is still hidden while it grows back in, so
    // the divider cannot see the pair yet; refresh it once the
    // entrance has landed.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshSplitDivider];
    });
}

+ (BOOL)hasSplitPairInHostView:(UIView *)hostView {
    return [self windowInSnapSlot:1 hostView:hostView excluding:nil] != nil
        && [self windowInSnapSlot:2 hostView:hostView excluding:nil] != nil;
}

/// The ratio kept so both halves get at least the least room a
/// half gets along the split.
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length {
    if (length <= 0) return 0.5;
    CGFloat minimum = MIN(0.45, (LCSplitMinimumLength + LCSplitGap / 2) / length);
    return MAX(minimum, MIN(1 - minimum, ratio));
}

+ (void)setSplitRatio:(CGFloat)ratio inHostView:(UIView *)hostView animated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (!hostView) return;
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    CGFloat length = stacksVertically ? hostView.bounds.size.height : hostView.bounds.size.width;
    LCSplitRatio = [self clampedSplitRatio:ratio length:length];
    for (NSInteger slot = 1; slot <= 2; slot++) {
        DecoratedAppSceneViewController *window = [self windowInSnapSlot:slot hostView:hostView excluding:nil];
        [window relayoutSplitFrameAnimated:animated updateInsets:updateInsets];
    }
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:animated];
    }
}

+ (void)swapSplitWindowsInHostView:(UIView *)hostView {
    DecoratedAppSceneViewController *first = [self windowInSnapSlot:1 hostView:hostView excluding:nil];
    DecoratedAppSceneViewController *second = [self windowInSnapSlot:2 hostView:hostView excluding:nil];
    if (!first || !second) return;
    [first dismissLights];
    [second dismissLights];
    first.snapSlot = 2;
    second.snapSlot = 1;
    // Each window keeps the size it had; the split flips with them.
    LCSplitRatio = 1 - LCSplitRatio;
    [first relayoutSplitFrameAnimated:YES updateInsets:YES];
    [second relayoutSplitFrameAnimated:YES updateInsets:YES];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:YES];
    }
}

/// Puts a snapped window in the frame its half now has — as the
/// divider moves, the halves swap, or the screen rotates — and
/// optionally tells the guest its new safe area.
- (void)relayoutSplitFrameAnimated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (self.snapSlot == 0 || self.isMaximized) return;
    CGRect frame = [self snapFrameForSlot:self.snapSlot];
    void (^place)(void) = ^{
        self.view.frame = frame;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    };
    void (^finish)(void) = ^{
        [self updateLightsVisibility];
        if (updateInsets) {
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:place completion:^(BOOL finished) {
            finish();
        }];
    } else {
        place();
        finish();
    }
}

// The frame a snapped window fills: its share of the whole host
// view — edge to edge, status bar and Dynamic Island area
// included, nothing avoided — with the narrow split gap between
// the halves where the divider pill sits. The guest is told the
// safe area it covers (applyWindowedInsetsToSettings:), so its
// own layout keeps clear of the status bar.
- (CGRect)snapFrameForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : self.view.window.bounds;
    // Clamped for this length too, so a rotation into a shorter
    // split never leaves a half below the least room.
    CGFloat length = host.size.height >= host.size.width ? host.size.height : host.size.width;
    CGFloat ratio = [DecoratedAppSceneViewController clampedSplitRatio:LCSplitRatio length:length];
    if (host.size.height >= host.size.width) {
        CGFloat split = round(host.size.height * ratio);
        if (slot == 1) {
            return CGRectMake(host.origin.x, host.origin.y, host.size.width, split - LCSplitGap / 2);
        }
        CGFloat y = host.origin.y + split + LCSplitGap / 2;
        return CGRectMake(host.origin.x, y, host.size.width, CGRectGetMaxY(host) - y);
    }
    CGFloat split = round(host.size.width * ratio);
    if (slot == 1) {
        return CGRectMake(host.origin.x, host.origin.y, split - LCSplitGap / 2, host.size.height);
    }
    CGFloat x = host.origin.x + split + LCSplitGap / 2;
    return CGRectMake(x, host.origin.y, CGRectGetMaxX(host) - x, host.size.height);
}

// Which half a finger at `location` (in the host view) would snap
// to, or 0 away from the edges: the top 44pt, the bottom 110pt
// (a finger holding the top strip of a tall window can't reach
// the bottom edge), 40pt at the sides in landscape. While a
// preview is already showing for a half, that half's zone
// stretches by the exit hysteresis, so the preview holds
// until the finger has clearly left — the same rule at
// drag end, where the preview is still up when this runs.
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location {
    UIView *hostView = self.view.superview;
    if (!hostView) return 0;
    CGRect host = hostView.bounds;
    CGFloat topZone = LCSnapTopZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat bottomZone = LCSnapBottomZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneFirst = LCSnapSideZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneSecond = LCSnapSideZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    if (host.size.height >= host.size.width) {
        if (location.y <= host.origin.y + topZone) return 1;
        if (location.y >= CGRectGetMaxY(host) - bottomZone) return 2;
    } else {
        if (location.x <= host.origin.x + sideZoneFirst) return 1;
        if (location.x >= CGRectGetMaxX(host) - sideZoneSecond) return 2;
    }
    return 0;
}

/// Builds the snap preview once, without putting it on
/// screen: a drag pre-creates it at its start, so the
/// first move into a snap zone does not pay for the blur
/// view's creation mid-drag.
- (void)lc_ensureSnapPreviewView {
    if (self.snapPreviewView) return;
    UIView *preview = [[UIView alloc] initWithFrame:CGRectZero];
    preview.userInteractionEnabled = NO;
    preview.alpha = 0;
    preview.clipsToBounds = YES;
    preview.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
    preview.layer.borderWidth = 1;
    preview.layer.cornerRadius = LCWindowCornerRadius;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    glass.frame = preview.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:glass];
    // A light wash, so it reads as a place for the window
    // rather than glass alone.
    UIView *wash = [[UIView alloc] initWithFrame:preview.bounds];
    wash.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    wash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:wash];
    self.snapPreviewView = preview;
}

/// The glass outline of where a dragged window would go, as
/// zContainer draws it: an ultra-thin material blur with a light
/// white wash over it, so the half reads as frosted glass rather
/// than a clear tint the desktop shows sharply through, and a
/// white border. It grows into place out of a little smaller,
/// under the dragged window and over the others. The frame
/// lands in one step and only transform and alpha animate:
/// animating the frame re-laid-out and re-blurred the whole
/// half on every animation frame, which is what stuttered.
- (void)showSnapPreviewForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    // Already showing for this half: every drag move inside
    // the zone lands here, and none of them may touch the
    // view hierarchy or restart anything.
    if (slot == self.snapPreviewSlot && self.snapPreviewView.superview == hostView) return;
    [self lc_ensureSnapPreviewView];
    UIView *preview = self.snapPreviewView;
    NSArray<UIView *> *subviews = hostView.subviews;
    if (preview.superview != hostView || [subviews indexOfObject:preview] > [subviews indexOfObject:self.view]) {
        [preview removeFromSuperview];
        [hostView insertSubview:preview belowSubview:self.view];
    }
    preview.hidden = NO;
    BOOL isAppearing = self.snapPreviewSlot == 0;
    self.snapPreviewSlot = slot;
    // Caught mid-fade-out (model alpha already 0, the fade
    // still running): kill the fade outright rather than
    // letting begin-from-current-state blend two animations
    // over the blur.
    if (preview.alpha == 0 && preview.layer.animationKeys.count) {
        [preview.layer removeAllAnimations];
    }
    preview.frame = [self snapFrameForSlot:slot];
    if (isAppearing) {
        preview.transform = CGAffineTransformMakeScale(0.92, 0.92);
        preview.alpha = 0;
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        preview.alpha = 1;
        preview.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)hideSnapPreview {
    // Not showing: nothing to fade. (A fade-out already
    // running has slot 0 too, and needs no second one.)
    if (self.snapPreviewSlot == 0) return;
    self.snapPreviewSlot = 0;
    UIView *preview = self.snapPreviewView;
    // Alpha only: the frame and transform stay where they
    // are while it fades, so hiding never re-blurs.
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        preview.alpha = 0;
    } completion:^(BOOL finished) {
        if (self.snapPreviewSlot == 0 && preview.alpha == 0) {
            [preview removeFromSuperview];
            preview.transform = CGAffineTransformIdentity;
        }
    }];
}

// Snaps into a half, remembering the floating small-window frame
// first so restoreSmallWindow (and dragging the snapped window)
// can go back to it. With `showPicker`, the other half then
// offers the installed apps to open beside this one, unless a
// window already fills it.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker {
    if (slot != 1 && slot != 2) return;
    self.isOpeningIntoSplitSlot = NO;
    // Snapping again ends any promotion this window itself was
    // under; the pair it forms now is the one that counts.
    self.splitLinkagePartnerUUID = nil;
    // A partner this window's leaving promoted to full screen
    // comes back into the other half, unless a window already
    // fills it — then the marker is dropped and that window is
    // the partner. Either way no picker is offered for a half
    // that is spoken for.
    DecoratedAppSceneViewController *linkagePartner = [self splitLinkagePartnerWindow];
    BOOL restoresLinkagePartner = linkagePartner && ![self windowInSnapSlot:3 - slot];
    if (linkagePartner && !restoresLinkagePartner) {
        linkagePartner.splitLinkagePartnerUUID = nil;
    }
    // A half already filled: from the other half this swaps with
    // its window; from a floating or full-screen window, that
    // window floats again to make room, as zContainer's snap
    // manager has it. Two windows never share a half. The
    // occupant floating to make room must not promote the other
    // half: this window is about to fill the half it leaves.
    DecoratedAppSceneViewController *occupant = [self windowInSnapSlot:slot];
    if (occupant) {
        if (self.snapSlot == 3 - slot && !self.isMaximized) {
            [DecoratedAppSceneViewController swapSplitWindowsInHostView:self.view.superview];
            return;
        }
        occupant.suppressSplitLinkage = YES;
        [occupant restoreSmallWindow];
        occupant.suppressSplitLinkage = NO;
    } else if (![self windowInSnapSlot:3 - slot] && !restoresLinkagePartner) {
        // No partner yet: a new split starts even, whatever share
        // a previous pair ended on. A restored pair keeps the
        // share it had.
        LCSplitRatio = 0.5;
    }
    if (restoresLinkagePartner) {
        [self restoreSplitLinkagePartnerToSlot:3 - slot];
        showPicker = NO;
    }
    [self dismissLights];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.snapSlot == 0 && !self.isMaximized) {
        self.frameBeforeSnap = self.view.frame;
    }
    BOOL wasMaximized = self.isMaximized;
    self.snapSlot = slot;
    self.isMaximized = NO;
    self.view.hidden = NO;
    self.view.alpha = 1;
    if (wasMaximized) {
        [self updateVerticalConstraints];
    }
    [self.view.superview bringSubviewToFront:self.view];
    CGRect frame = [self snapFrameForSlot:slot];
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.frame = frame;
        self.view.layer.borderWidth = 1;
        self.view.layer.cornerRadius = LCWindowCornerRadius;
        self.resizeHandle.alpha = 0;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        if (self.snapSlot != 0 && !self.isMaximized) {
            self.view.frame = [self snapFrameForSlot:self.snapSlot];
        }
        [self updateLightsVisibility];
        // Now the frame is final, the safe area it covers is
        // known; tell the guest.
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
    }];
    [self refreshSplitDivider];
    if (showPicker) {
        [self showSplitPickerForOtherHalf];
    }
}

/// Whether another visible window already fills `slot`.
- (BOOL)isSnapSlotOccupied:(NSInteger)slot {
    return [self windowInSnapSlot:slot] != nil;
}

// The other half while it waits for its app: a home-screen-style
// grid of the installed apps that can run with multitasking.
// Picking one opens it in that half — a running window moves
// there, a new one opens straight into it. The close button
// dismisses the picker and leaves this window in its half.
- (void)showSplitPickerForOtherHalf {
    NSInteger otherSlot = 3 - self.snapSlot;
    UIView *hostView = self.view.superview;
    if (!hostView || [self isSnapSlotOccupied:otherSlot]) return;
    __weak typeof(self) weakSelf = self;
    UIViewController *pickerVC = [MultitaskManager makeSplitScreenPickerWithExcludingContainer:self.dataUUID onPick:^(NSString * _Nullable container, NSString *bundlePath, NSString *name) {
        [weakSelf splitPickerPickedContainer:container bundlePath:bundlePath slot:otherSlot];
    } onCancel:^{
        [weakSelf cancelSplitPicker];
    }];
    self.splitPickerVC = pickerVC;
    self.splitPickerSlot = otherSlot;
    pickerVC.view.frame = [self snapFrameForSlot:otherSlot];
    pickerVC.view.layer.cornerRadius = LCWindowCornerRadius;
    pickerVC.view.layer.cornerCurve = kCACornerCurveContinuous;
    pickerVC.view.clipsToBounds = YES;
    // Rounded toward this window's half, as the app it waits for
    // will be; the outer corners run off the screen.
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    BOOL pickerIsFirst = otherSlot == 1;
    if (stacksVertically) {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    } else {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    }
    UIViewController *parentVC = self.parentViewController ?: self;
    [parentVC addChildViewController:pickerVC];
    [hostView addSubview:pickerVC.view];
    [pickerVC didMoveToParentViewController:parentVC];
    // The picker fades in over the desktop behind the empty half.
    pickerVC.view.alpha = 0;
    [UIView animateWithDuration:0.25 animations:^{
        pickerVC.view.alpha = 1;
    }];
}

- (void)dismissSplitPicker {
    UIViewController *pickerVC = self.splitPickerVC;
    if (!pickerVC) return;
    self.splitPickerVC = nil;
    self.splitPickerSlot = 0;
    [pickerVC willMoveToParentViewController:nil];
    [UIView animateWithDuration:0.2 animations:^{
        pickerVC.view.alpha = 0;
    } completion:^(BOOL finished) {
        [pickerVC.view removeFromSuperview];
        [pickerVC removeFromParentViewController];
    }];
}

/// The picker was cancelled with the other half still
/// empty: rather than leaving this window in its half over
/// the desktop, it takes the whole screen, in the same
/// order a partner promoted by the other half leaving
/// does — maximize, then drop the slot, then corners and
/// divider. frameBeforeSnap survives maximizeWindow while
/// a slot is held, so 小窗 still returns to the small
/// window. If the other half has since been filled, or
/// this window is not in a half any more, cancelling only
/// dismisses the picker.
- (void)cancelSplitPicker {
    [self dismissSplitPicker];
    if (self.snapSlot == 0 || self.isMaximized) return;
    if ([self windowInSnapSlot:3 - self.snapSlot]) return;
    [self maximizeWindow];
    self.snapSlot = 0;
    [self updateWindowCornerMask];
    [self refreshSplitDivider];
}

- (void)splitPickerPickedContainer:(NSString *)container bundlePath:(NSString *)bundlePath slot:(NSInteger)slot {
    [self dismissSplitPicker];
    // Already running: its window moves into the half.
    if (container.length > 0) {
        for (UIView *subview in self.view.superview.subviews) {
            DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
            if ([other isKindOfClass:DecoratedAppSceneViewController.class]
                && other != self && [other.dataUUID isEqualToString:container]) {
                [other snapToSlot:slot showPicker:NO];
                return;
            }
        }
    }
    // Otherwise it opens there: the pending slot puts the new
    // window straight into the half.
    [MultitaskManager requestPendingSplitSlot:slot];
    [MultitaskManager launchSplitScreenCandidateWithBundlePath:bundlePath container:container];
}

// Back to the floating small window: the frame from before it
// snapped or maximized, or a default centred small window when
// there is none.
- (void)restoreSmallWindow {
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    [self dismissLights];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    self.splitLinkagePartnerUUID = nil;
    // Shrinking out of a half: the other half takes the whole
    // screen (unless this window is only floating to make room
    // for another window snapping into its half).
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    BOOL wasMaximized = self.isMaximized;
    self.snapSlot = 0;
    self.isMaximized = NO;
    if (wasMaximized) {
        [self updateVerticalConstraints];
    }
    CGRect frame = self.frameBeforeSnap;
    if (CGRectIsEmpty(frame)) {
        BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
        CGSize size = isLandscape ? CGSizeMake(423, 320 + LCWindowTopStripHeight) : CGSizeMake(320, 423 + LCWindowTopStripHeight);
        CGPoint center = self.view.superview ? self.view.superview.center : self.view.center;
        frame = CGRectMake(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height);
        if (!isLandscape) {
            // The same measured offset as a first-open
            // small window (see setupDecoratedView).
            frame.origin.x -= 2.7;
            frame.origin.y -= 10.8;
        }
    }
    frame = [self lc_clampedFloatingFrame:frame];
    [self.view.superview bringSubviewToFront:self.view];
    [self refreshSplitDivider];
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.frame = frame;
        self.view.layer.borderWidth = 1;
        self.view.layer.cornerRadius = LCWindowCornerRadius;
        self.resizeHandle.alpha = 1;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    } completion:^(BOOL finished) {
        // Unconditional: however the animation ended, the
        // transition is over and the final frame stands.
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:frame];
        [self updateLightsVisibility];
        [self updateOriginalFrame];
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
    }];
}

#pragma mark - Close / minimize / maximize

- (void)closeWindow {
    if (self.stashTab) {
        [self.stashTab removeFromSuperview];
        self.stashTab = nil;
    }
    self.isStashed = NO;
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    // Closing one half: the other takes the whole screen, for
    // good — and no marker naming this window survives it.
    [self promoteSplitPartnerToFullScreenCanReturn:NO];
    [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
    // The divider goes with the pair; refresh once the window is
    // actually gone too (appSceneVCAppDidExit:).
    [self refreshSplitDivider];
    _isAppTerminationRequested = true;
    if ([_appSceneVC isAppRunning]) {
        [_appSceneVC terminate];
    } else {
        [self appSceneVCAppDidExit:self.appSceneVC];
    }
}

- (void)minimizeWindow {
    [self dismissLights];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.view.hidden || self.isMinimizing) return;
    self.isOpeningIntoSplitSlot = NO;
    // Minimizing one half: the other takes the whole screen until this
    // window comes back to its half.
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    // zc's minimize: a picture of the window goes into the dock in its
    // place, and the window itself hides at once, untouched — nothing that
    // moves or resizes the window meanwhile can throw the animation off, and
    // the app isn't scaled on the way.
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    self.view.alpha = 1;
    UIView *hostView = self.view.superview;
    UIView *flyer = hostView ? [self pictureOfWindow] : nil;
    if (flyer) {
        // Over the other windows, under the dock it goes into.
        [hostView addSubview:flyer];
    }
    [self hideInDock];
    if (!flyer) return;
    self.dockFlyer = flyer;

    void (^landed)(BOOL) = ^(BOOL finished) {
        [flyer removeFromSuperview];
    };
    CGRect icon = [MultitaskDockManager.shared iconFrameForAppUUID:self.dataUUID in:hostView];
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (CGRectIsNull(icon) || reduceMotion) {
        // With no dock showing, or with Reduce Motion on, it fades away
        // where it is.
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            flyer.alpha = 0;
            if (!reduceMotion) {
                flyer.transform = CGAffineTransformMakeScale(0.85, 0.85);
            }
        } completion:landed];
        return;
    }
    // Into its app's icon, as a Mac window goes into the Dock: it shrinks
    // as it sets off, follows into the icon, and fades there.
    CGFloat scale = [self scaleIntoRect:icon];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        flyer.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    } completion:landed];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        flyer.transform = CGAffineTransformMakeScale(scale, scale);
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:LCDockAnimationDuration * (1 - LCDockFadeShare) options:UIViewAnimationOptionCurveEaseIn animations:^{
        flyer.alpha = 0;
    } completion:nil];
}

/// A picture of the window where it is, with its corners and shadow, to go
/// into the dock in its place. Nil when there's nothing to picture.
- (UIView *)pictureOfWindow {
    if (CGRectIsEmpty(self.view.bounds)) return nil;
    UIView *picture = [self.view snapshotViewAfterScreenUpdates:NO];
    if (!picture) return nil;
    UIView *flyer = [[UIView alloc] initWithFrame:self.view.frame];
    flyer.userInteractionEnabled = NO;
    picture.frame = flyer.bounds;
    [flyer addSubview:picture];
    // The picture stops at the window's edges, so its shadow goes around it.
    CALayer *windowLayer = self.view.layer;
    flyer.layer.shadowColor = windowLayer.shadowColor;
    flyer.layer.shadowOpacity = windowLayer.shadowOpacity;
    flyer.layer.shadowRadius = windowLayer.shadowRadius;
    flyer.layer.shadowOffset = windowLayer.shadowOffset;
    flyer.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:flyer.bounds cornerRadius:windowLayer.cornerRadius].CGPath;
    return flyer;
}

/// Hides the window as it goes into the dock, and sends it behind the
/// others, so the dock brings it back in front.
- (void)hideInDock {
    self.isMinimizing = NO;
    self.view.hidden = YES;
    // A window that leaves the stage drops its tap-outside scrim with it —
    // a hidden window must never carry one back in when it returns.
    [self setTapOutsideScrimVisible:NO];
    [self.view.superview sendSubviewToBack:self.view];
    // A tucked-away window comes back out while it's hidden, so it shows on
    // screen when the multitask dock brings it back.
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
}

- (void)restoreFromDock {
    // A window brought back before its picture reached the dock comes
    // straight back out.
    [self.dockFlyer removeFromSuperview];
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    UIView *hostView = self.view.superview;
    CGRect icon = hostView ? [MultitaskDockManager.shared iconFrameForAppUUID:self.dataUUID in:hostView] : CGRectNull;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    if (CGRectIsNull(icon) || reduceMotion) {
        // With no dock showing, or with Reduce Motion on, it fades in where
        // it is.
        self.view.alpha = 0;
        if (!reduceMotion) {
            self.view.transform = CGAffineTransformMakeScale(0.85, 0.85);
        }
        self.view.hidden = NO;
        [UIView animateWithDuration:0.25 delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
            self.view.alpha = 1;
            self.view.transform = CGAffineTransformIdentity;
        } completion:nil];
        return;
    }
    // Out of its app's icon, the way it went in: it leaves the icon small
    // and grows as it gets back to where it was. Its size stays as it is, so
    // the app isn't resized on the way.
    CGPoint center = self.view.center;
    self.view.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    CGFloat scale = [self scaleIntoRect:icon];
    self.view.transform = CGAffineTransformMakeScale(scale, scale);
    self.view.alpha = 0;
    self.view.hidden = NO;
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.center = center;
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseIn animations:^{
        self.view.transform = CGAffineTransformIdentity;
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
        self.view.alpha = 1;
    } completion:nil];
}

/// How much to shrink the window for it to fit in `rect`.
- (CGFloat)scaleIntoRect:(CGRect)rect {
    CGSize size = self.view.bounds.size;
    return MIN(rect.size.width, rect.size.height) / MAX(MAX(size.width, size.height), 1);
}

- (void)minimizeWindowPiP {
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    [self refreshSplitDivider];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.alpha = 0;
    } completion:^(BOOL finished) {
        self.view.hidden = YES;
        [self setTapOutsideScrimVisible:NO];
    }];
}

- (void)unminimizeWindowPiP {
    self.view.layer.masksToBounds = YES;
    [self prepareToReturnToStage];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.hidden = NO;
        self.view.alpha = 1;
    } completion:^(BOOL finished) {
        [self refreshSplitDivider];
    }];
}

// The green button and the menu's 全屏: full screen from a small
// or split window, and back to exactly that state from full
// screen (a split window returns to its half, a small one to its
// frame). The menu's 小窗 always lands on the small window.
- (void)maximizeWindow {
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    [self.view layoutIfNeeded];
    if (self.isMaximized) {
        // Leaving full screen by hand ends any promotion: the
        // window it was promoted for no longer restores it.
        // (Restoring a promoted partner clears the marker
        // before calling this, so that path is unaffected.)
        self.splitLinkagePartnerUUID = nil;
        self.isMaximized = NO;
        [self setLightsExpanded:NO animated:NO];
        CGRect newFrame;
        if (self.snapSlot != 0) {
            newFrame = [self snapFrameForSlot:self.snapSlot];
        } else {
            newFrame = [self lc_floatingFrameFromOriginalFrame];
        }
        [self updateVerticalConstraints];
        [self refreshSplitDivider];
        __weak typeof(self) weakSelf = self;
        self.isWindowFrameTransitioning = YES;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.view.frame = newFrame;
            self.view.layer.borderWidth = 1;
            self.view.layer.cornerRadius = LCWindowCornerRadius;
            self.resizeHandle.alpha = self.snapSlot != 0 ? 0 : 1;
            [self updateWindowCornerMask];
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            // Unconditional clear, and the settled frame
            // written back over anything a settings sync
            // tried to place mid-flight.
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
    } else {
        if (self.isStashed) {
            [self unstashAnimated:NO];
        }
        if (self.snapSlot == 0) {
            // Where 小窗 returns to from full screen.
            self.frameBeforeSnap = self.view.frame;
            [self updateOriginalFrame];
        }
        self.isWindowFrameTransitioning = YES;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.isMaximized = YES;
            [self setLightsExpanded:NO animated:NO];
            [self updateVerticalConstraints];
            [self refreshSplitDivider];

            self.view.layer.borderWidth = 0;
            self.view.layer.cornerRadius = 0;
            self.resizeHandle.alpha = 0;
            [self updateWindowCornerMask];

            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];

            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            // Unconditional clear, and the settled frame
            // written back over anything a settings sync
            // tried to place mid-flight.
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
    }
}

#pragma mark - App scene delegate

- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc {
    BOOL skipTerminationScreen = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCSkipTerminatedScreen"];
    BOOL isManual = _isAppTerminationRequested;
    if (isManual || skipTerminationScreen) {
        // The app leaving its half — closed by hand (already
        // promoted in closeWindow, so this finds no partner) or
        // exited on its own — leaves the other half the whole
        // screen.
        [self promoteSplitPartnerToFullScreenCanReturn:NO];
        [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        [dock removeRunningApp:self.dataUUID];
        if (self.stashTab) {
            [self.stashTab removeFromSuperview];
            self.stashTab = nil;
        }
        self.isStashed = NO;
        self.dockFlyer = nil;

        [self cancelLightsAutoDismiss];
        [self dismissSplitPicker];
        [self hideSnapPreview];
        self.view.layer.masksToBounds = NO;
        // No exit animation: whether the red dot closed it or the
        // app exited on its own, the window is simply removed.
        self.view.hidden = YES;
        UIView *hostView = self.view.superview;
        [self.view removeFromSuperview];
        if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
            [(VirtualWindowsHostView *)hostView refreshSplitDivider];
        }

        if (skipTerminationScreen) {
            [MultitaskRelaunchManager scheduleRelaunchIfNeededWithBundleId:self.appSceneVC.bundleId dataUUID:self.dataUUID isManualTermination:isManual];
        }
    } else {
        UILabel *label = [[UILabel alloc] initWithFrame:self.view.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.numberOfLines = 0;
        label.text = NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", @"");
        label.textAlignment = NSTextAlignmentCenter;
        [self.view insertSubview:label atIndex:0];
    }
}

- (void)appSceneVC:(AppSceneViewController*)vc didInitializeWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
            [vc appTerminationCleanUp];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"lc.common.error".loc message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.copy".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                UIPasteboard.generalPasteboard.string = error.localizedDescription;
            }]];
            [self presentViewController:alert animated:YES completion:nil];
        } else {
            self.pid = vc.pid;
            [self updateOriginalFrame];
            if (self.pidAvailableHandler) {
                self.pidAvailableHandler(@(self.pid), nil);
            }
        }
    });
}

- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc {
    // Set up initial settings such as frame, safe area, etc
    [self appSceneVC:vc didUpdateFromSettings:vc.presenter.scene.settings.mutableCopy transitionContext:nil lifecycleActionType:0];
}

- (void)appSceneVC:(AppSceneViewController*)vc didUpdateFromSettings:(UIMutableApplicationSceneSettings *)baseSettings transitionContext:(id)newContext lifecycleActionType:(uint32_t)actionType {
    [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        settings.userInterfaceStyle = baseSettings.userInterfaceStyle;
        settings.interfaceOrientation = baseSettings.interfaceOrientation;
        settings.deviceOrientation = baseSettings.deviceOrientation;
        settings.foreground = YES;

        if (self.isMaximized) {
            [self updateMaximizedFrameWithSettings:settings];
        } else {
            [self updateWindowedFrameWithSettings:settings];
        }
        CGRect newFrame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height);

        if (UIInterfaceOrientationIsLandscape(baseSettings.interfaceOrientation)) {
            settings.frame = CGRectMake(0, 0, newFrame.size.height, newFrame.size.width);
        } else {
            settings.frame = CGRectMake(0, 0, newFrame.size.width, newFrame.size.height);
        }
    }];
}

#pragma mark - Tap-outside scrim

- (void)setTapOutsideScrimVisible:(BOOL)visible {
    if (visible) {
        if (self.tapOutsideScrim) return;
        UIView *scrim = [[UIView alloc] initWithFrame:self.view.bounds];
        scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Fade in with the dock's expansion instead of snapping
        // on: an instant full-screen dim reads as a black flash.
        scrim.alpha = 0;
        // The scrim must carry a slight tint: fully clear views
        // do not claim touches in this window stack. Black 0.20
        // while the dock is expanded, matching the quick
        // switch's dim.
        scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.20];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapOutsideScrimTapped)];
        [scrim addGestureRecognizer:tap];
        // Above the scene view, below the window controls and the
        // resize handle, which must stay interactive.
        NSInteger targetIndex = (NSInteger)self.view.subviews.count;
        for (UIView *above in @[self.lightsView ?: [NSNull null], self.resizeHandle ?: [NSNull null]]) {
            if ([above isKindOfClass:UIView.class]) {
                NSInteger index = [self.view.subviews indexOfObject:above];
                if (index != NSNotFound) {
                    targetIndex = MIN(targetIndex, index);
                }
            }
        }
        [self.view insertSubview:scrim atIndex:targetIndex];
        self.tapOutsideScrim = scrim;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 1;
        } completion:nil];
    } else {
        UIView *scrim = self.tapOutsideScrim;
        if (!scrim) return;
        self.tapOutsideScrim = nil;
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 0;
        } completion:^(BOOL finished) {
            [scrim removeFromSuperview];
        }];
    }
}

- (void)tapOutsideScrimTapped {
    // The tap is consumed by the scrim (the guest app never sees
    // it); all it does is collapse the dock.
    [[MultitaskDockManager shared] toggleDockCollapse];
}

#pragma mark - Tucking away (zc2.0 side pull)

/// The screen's safe area, in the view the windows are in.
- (CGRect)lc_screenSafeArea {
    UIView *hostView = self.view.superview;
    CGRect bounds = hostView ? hostView.bounds : self.view.window.bounds;
    if (CGRectIsEmpty(bounds)) {
        bounds = UIScreen.mainScreen.bounds;
    }
    return UIEdgeInsetsInsetRect(bounds, self.view.window.safeAreaInsets);
}

/// The part of the screen a window tucks against: its safe area.
- (CGRect)stashArea {
    return [self lc_screenSafeArea];
}

/// Which side to tuck the window into as it's let go: the side it's flung
/// toward, or the one it's past half way. -1 for the left, 1 for the right,
/// 0 for neither.
- (NSInteger)stashSideForVelocity:(CGPoint)velocity flung:(BOOL)flung {
    if (flung) {
        return velocity.x < 0 ? -1 : 1;
    }
    CGRect area = [self stashArea];
    CGRect frame = self.view.frame;
    if (frame.size.width <= 0) {
        return 0;
    }
    if ((CGRectGetMinX(area) - CGRectGetMinX(frame)) / frame.size.width >= LCStashOffscreenShare) {
        return -1;
    }
    if ((CGRectGetMaxX(frame) - CGRectGetMaxX(area)) / frame.size.width >= LCStashOffscreenShare) {
        return 1;
    }
    return 0;
}

/// Where a window tucked into a side sits: past it, all but the handle, at
/// the same height.
- (CGRect)stashedFrameIntoLeftSide:(BOOL)left fromFrame:(CGRect)frame {
    CGRect area = [self stashArea];
    frame.origin.x = left ? CGRectGetMinX(area) - frame.size.width + LCStashTabWidth : CGRectGetMaxX(area) - LCStashTabWidth;
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Where a window brought back out of a side sits: fully on screen, against
/// that side, at the same height.
- (CGRect)frameOutOfStash:(CGRect)frame {
    CGRect area = [self stashArea];
    if (frame.size.width >= area.size.width - LCStashReturnMargin * 2) {
        frame.origin.x = CGRectGetMinX(area);
    } else {
        frame.origin.x = self.stashesLeft ? CGRectGetMinX(area) + LCStashReturnMargin : CGRectGetMaxX(area) - frame.size.width - LCStashReturnMargin;
    }
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Tucks the window into a side, as iPadOS tucks away a Stage Manager window.
- (void)stashIntoLeftSide:(BOOL)left {
    self.isStashed = YES;
    self.stashesLeft = left;
    [self showStashTab];
    CGRect frame = [self stashedFrameIntoLeftSide:left fromFrame:self.view.frame];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.view.frame = frame;
        self.stashTab.alpha = 1;
        self.resizeHandle.alpha = 0;
        [self updateLightsVisibility];
    } completion:nil];
}

- (void)unstashAnimated:(BOOL)animated {
    if (!self.isStashed) {
        return;
    }
    self.isStashed = NO;
    CGRect frame = [self frameOutOfStash:self.view.frame];
    UIView *tab = self.stashTab;
    void (^changes)(void) = ^{
        self.view.frame = frame;
        tab.alpha = 0;
        self.resizeHandle.alpha = self.isMaximized ? 0 : 1;
        [self updateLightsVisibility];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
    [self updateOriginalFrame];
    [self layoutTrafficLightsAnimated:NO];
}

/// A drag on the handle pulls the window out wherever the finger takes it.
- (void)leaveStashForDrag {
    self.isStashed = NO;
    UIView *tab = self.stashTab;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        tab.alpha = 0;
        self.resizeHandle.alpha = 1;
        [self updateLightsVisibility];
    } completion:^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
        }
    }];
}

- (void)stashTabTapped {
    [self unstashAnimated:YES];
}

/// The handle over the sliver of a tucked-away window left on screen: glass,
/// with a chevron pointing back onto the screen.
- (void)showStashTab {
    if (!self.stashTab) {
        UIVisualEffectView *tab = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
        tab.clipsToBounds = YES;
        tab.layer.cornerRadius = LCWindowCornerRadius;
        tab.layer.cornerCurve = kCACornerCurveContinuous;
        tab.alpha = 0;

        UIImageView *chevron = [[UIImageView alloc] init];
        chevron.translatesAutoresizingMaskIntoConstraints = NO;
        chevron.tintColor = [UIColor colorWithWhite:1.0 alpha:0.9];
        chevron.tag = 1;
        [tab.contentView addSubview:chevron];
        [NSLayoutConstraint activateConstraints:@[
            [chevron.centerXAnchor constraintEqualToAnchor:tab.contentView.centerXAnchor],
            [chevron.centerYAnchor constraintEqualToAnchor:tab.contentView.centerYAnchor],
        ]];

        [tab addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(stashTabTapped)]];
        UIPanGestureRecognizer *pull = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
        pull.maximumNumberOfTouches = 1;
        [tab addGestureRecognizer:pull];

        tab.isAccessibilityElement = YES;
        tab.accessibilityTraits = UIAccessibilityTraitButton;
        self.stashTab = tab;
    }
    UIVisualEffectView *tab = self.stashTab;
    BOOL left = self.stashesLeft;
    CGRect bounds = self.view.bounds;
    // Over the part left on screen, rounded on that side as the window is.
    tab.frame = left ? CGRectMake(bounds.size.width - LCStashTabWidth, 0, LCStashTabWidth, bounds.size.height) : CGRectMake(0, 0, LCStashTabWidth, bounds.size.height);
    tab.autoresizingMask = UIViewAutoresizingFlexibleHeight | (left ? UIViewAutoresizingFlexibleLeftMargin : UIViewAutoresizingFlexibleRightMargin);
    tab.layer.maskedCorners = left ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner) : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    UIImageView *chevron = (UIImageView *)[tab.contentView viewWithTag:1];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
    chevron.image = [[UIImage systemImageNamed:left ? @"chevron.compact.right" : @"chevron.compact.left"] imageWithConfiguration:configuration];
    tab.accessibilityLabel = @"Show Window";
    if (tab.superview != self.view) {
        [self.view addSubview:tab];
    }
    [self.view bringSubviewToFront:tab];
}

#pragma mark - Drag and resize

// The window drags by the transparent strip along its top edge
// (topStripView, above the guest scene and below the capsule, so
// capsule taps still reach the buttons and everything below the
// strip is the app's). Dragging to the top or bottom of the
// screen previews the half it would fill; letting go there snaps
// it into that half and offers the apps for the other half.
// Full screen the strip is hidden and there is no drag.
- (void)moveWindow:(UIPanGestureRecognizer*)sender {
    if (_isMaximized) return;
    // A window on its way out — minimizing, or fading into
    // picture in picture (model alpha already 0) — is not
    // grabbed back by its strip: the exit finishes and the
    // drag never starts. An entrance's model alpha is
    // already 1, so a window grabbed while it grows in
    // still drags (below).
    if (self.isMinimizing || self.view.alpha < 0.99) return;

    CGPoint finger = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        // The finger takes the window over from whatever
        // transition was running — entrance, snap, restore,
        // settle: finish it now (their completions write
        // the settled frame unconditionally) rather than
        // fighting its animation for the transform the
        // drag is about to drive.
        if (self.view.layer.animationKeys.count) {
            [self.view.layer removeAllAnimations];
        }
        if (self.isStashed) {
            // Pulling a tucked-away window out: it comes fully on screen
            // under the finger, and the handle goes away.
            self.view.frame = [self frameOutOfStash:self.view.frame];
            [self leaveStashForDrag];
        }
        [self dismissLights];
        [self dismissSplitPicker];
        [self raiseWindowForTouch];
        // Built now, inserted only if a snap zone is
        // reached: creating the blur view on the first
        // move into a zone stuttered the drag.
        [self lc_ensureSnapPreviewView];
        self.isDraggingFloatingWindow = YES;
        self.dragOriginSlot = self.snapSlot;
        self.dragLastFingerLocation = finger;
        self.dragTranslation = CGPointZero;
        self.dragBaseTransform = self.view.transform;
        self.dragSnapSlot = -1;
        // The resize arc's luminance sampling watches the
        // guest corner under it, which travels with the
        // window: sampling it again on every move is work
        // for a colour that cannot change by moving.
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:YES];
        if (self.snapSlot == 0) {
            // The floating frame this drag started from, so a
            // snap at the end of it can return here.
            self.frameBeforeSnap = self.view.frame;
        } else {
            // Dragging a snapped window takes it out of its half,
            // back at its small-window size under the finger at
            // the same point along its top strip; letting go at
            // an edge snaps it again (below), so split and small
            // window are both reachable by drag. The other half
            // takes the whole screen behind the drag; letting go
            // at an edge snaps this window back in and restores
            // the pair (or swaps the halves) in snapToSlot:.
            self.isOpeningIntoSplitSlot = NO;
            [self promoteSplitPartnerToFullScreenCanReturn:YES];
            CGRect snapped = self.view.frame;
            CGSize size = CGRectIsEmpty(self.frameBeforeSnap) ? snapped.size : self.frameBeforeSnap.size;
            CGFloat along = snapped.size.width > 0 ? (finger.x - CGRectGetMinX(snapped)) / snapped.size.width : 0.5;
            along = MAX(0, MIN(1, along));
            self.snapSlot = 0;
            self.resizeHandle.alpha = 1;
            [self updateWindowCornerMask];
            self.view.frame = CGRectMake(finger.x - along * size.width,
                                         finger.y - LCWindowTopStripHeight / 2,
                                         size.width, size.height);
            [self refreshSplitDivider];
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
        if (self.dragOriginSlot == 0) {
            // The pan only began once the finger had
            // travelled its recognition threshold; that
            // travel is the drag's first step, applied
            // now so the window keeps the grab offset it
            // was touched at, exactly as the old
            // frame-writing drag applied it. A window
            // dragged out of a half was just placed under
            // the finger above, so it starts from zero
            // instead of overshooting by the threshold.
            self.dragTranslation = [sender translationInView:self.view.superview];
            [self lc_applyDragTranslation];
        }
        // The finger may already stand in a snap zone (a
        // snapped window grabbed by its strip at the top
        // edge): preview that half from the first moment,
        // as the old frame-writing drag did.
        [self lc_updateSnapPreviewForFingerLocation:finger];
        return;
    }

    if (!self.isDraggingFloatingWindow) return;

    if (sender.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = CGPointMake(finger.x - self.dragLastFingerLocation.x,
                                    finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // A move that went nowhere (coalesced touch
        // samples repeat) writes nothing and re-judges
        // nothing: the snap zone cannot have changed
        // under a still finger.
        if (delta.x == 0 && delta.y == 0) return;
        self.dragTranslation = CGPointMake(self.dragTranslation.x + delta.x,
                                           self.dragTranslation.y + delta.y);
        [self lc_applyDragTranslation];
        // The remembered frame updates once, when the drag
        // ends — not on every move.
        [self lc_updateSnapPreviewForFingerLocation:finger];
    } else if (sender.state == UIGestureRecognizerStateEnded) {
        // The finger's last step, between the final move
        // and lifting, is travel too.
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // Judged while the preview is still up, so the
        // exit hysteresis applies to letting go too.
        CGPoint velocity = [sender velocityInView:self.view.superview];
        NSInteger slot = [self snapSlotForFingerLocation:finger];
        BOOL isFlungSideways = fabs(velocity.x) > LCStashFlingVelocity && fabs(velocity.x) > fabs(velocity.y) * 1.5;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        if (slot != 0 && !isFlungSideways) {
            // frameBeforeSnap must stay the floating frame from
            // before this drag reached the edge.
            CGRect floatingFrame = self.frameBeforeSnap;
            if (self.dragOriginSlot == 3 - slot && [self windowInSnapSlot:slot]) {
                // Dragged from one half onto the other: the two
                // windows swap halves instead of one floating.
                self.snapSlot = self.dragOriginSlot;
            }
            [self snapToSlot:slot showPicker:YES];
            if (!CGRectIsEmpty(floatingFrame)) {
                self.frameBeforeSnap = floatingFrame;
            }
        } else {
            // Flung to a side, or mostly past it: tuck into the edge like
            // zc2.0. Otherwise it settles wholly back on screen.
            NSInteger side = [self stashSideForVelocity:velocity flung:isFlungSideways];
            if (side != 0) {
                [self stashIntoLeftSide:side < 0];
            } else {
                [self lc_settleFloatingWindowAfterDrag];
            }
        }
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    } else if (sender.state == UIGestureRecognizerStateCancelled || sender.state == UIGestureRecognizerStateFailed) {
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        [self lc_settleFloatingWindowAfterDrag];
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    }
}

/// Puts the drag's travel on the view's transform. The
/// travel rides there, not on the frame: writing the
/// centre every move made UIKit recompute the window's
/// safe area as it crossed the screen's edges — a layout
/// pass through the whole window, the guest's layout
/// callback and its debounced scene sync behind it —
/// exactly where the snap zones are. A transform is the
/// compositor's alone: no layout, no safe area, no scene
/// geometry until the drop bakes it into the frame once.
/// Rounded to the pixel grid, so the guest's layer is
/// never resampled at a fractional offset while it
/// travels.
- (void)lc_applyDragTranslation {
    static CGFloat screenScale;
    static dispatch_once_t scaleOnce;
    dispatch_once(&scaleOnce, ^{
        screenScale = UIScreen.mainScreen.scale;
    });
    CGPoint applied = CGPointMake(round(self.dragTranslation.x * screenScale) / screenScale,
                                  round(self.dragTranslation.y * screenScale) / screenScale);
    self.view.transform = CGAffineTransformConcat(self.dragBaseTransform,
                                                  CGAffineTransformMakeTranslation(applied.x, applied.y));
}

/// Shows or hides the snap preview for where the finger
/// stands, only when the half it stands in has changed
/// since the last move: inside one zone every move used
/// to re-ask, and each ask walked the host's subviews to
/// confirm the preview was already where it belonged.
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger {
    NSInteger slot = [self snapSlotForFingerLocation:finger];
    if (slot == self.dragSnapSlot) return;
    self.dragSnapSlot = slot;
    if (slot != 0) {
        [self showSnapPreviewForSlot:slot];
    } else {
        [self hideSnapPreview];
    }
}

/// Lands the drag's travel in the frame, once, where the
/// finger let go: the transform goes back to what it was
/// when the drag began and the centre takes the travel,
/// pixel-rounded as it was applied, so the window does
/// not jump by the rounding at the drop. Everything
/// after the drag — snap, settle, the remembered frame,
/// the guest's safe area — reads the frame as it always
/// did.
- (void)lc_bakeDragTranslation {
    CGPoint translation = self.dragTranslation;
    self.dragTranslation = CGPointZero;
    self.view.transform = self.dragBaseTransform;
    if (translation.x == 0 && translation.y == 0) return;
    CGFloat screenScale = UIScreen.mainScreen.scale;
    CGPoint applied = CGPointMake(round(translation.x * screenScale) / screenScale,
                                  round(translation.y * screenScale) / screenScale);
    self.view.center = CGPointMake(self.view.center.x + applied.x,
                                   self.view.center.y + applied.y);
}

/// A floating drag ended without snapping: the window may
/// have been pulled partly off screen, so it settles
/// wholly back inside over 0.25s, and only then is its
/// remembered frame updated and the capsule re-placed
/// (layout skipped both while the drag ran).
- (void)lc_settleFloatingWindowAfterDrag {
    CGRect settled = [self lc_clampedFloatingFrame:self.view.frame];
    if (CGRectEqualToRect(settled, self.view.frame)) {
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.view.frame = settled;
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:settled];
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
    }];
}

- (void)resizeWindow:(UILongPressGestureRecognizer*)sender {
    if (_isMaximized || self.snapSlot != 0) return;
    // The finger in the host's coordinates: the window's
    // top-left stays put while it resizes, so the finger's
    // delta is the size's delta, with no rounding and no
    // threshold to travel first.
    CGPoint location = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        self.lastResizeLocation = location;
        [self dismissLights];
        [self hideSnapPreview];
        [self raiseWindowForTouch];
        return;
    }
    if (sender.state == UIGestureRecognizerStateEnded
        || sender.state == UIGestureRecognizerStateCancelled
        || sender.state == UIGestureRecognizerStateFailed) {
        [self updateOriginalFrame];
        return;
    }
    if (sender.state != UIGestureRecognizerStateChanged) return;

    CGPoint delta = CGPointMake(location.x - self.lastResizeLocation.x,
                                location.y - self.lastResizeLocation.y);
    self.lastResizeLocation = location;

    CGRect frame = self.view.frame;
    // At least 50, and never past the host's right or
    // bottom edge: the corner the finger holds stays on
    // screen, so the window cannot grow off it.
    CGRect host = self.view.superview ? self.view.superview.bounds : CGRectZero;
    CGFloat maxWidth = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxX(host) - frame.origin.x);
    CGFloat maxHeight = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxY(host) - frame.origin.y);
    frame.size.width = MIN(maxWidth, MAX(50, frame.size.width + delta.x));
    frame.size.height = MIN(maxHeight, MAX(50, frame.size.height + delta.y));
    self.view.frame = frame;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // A touch on the window but not its controls — the drag strip
    // included — closes them, as a touch on the app does. The
    // host's touch observer runs for the same touch too, so a
    // transition it just made is not undone here.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) {
        [self raiseWindowForTouch];
        return;
    }
    for (UITouch *touch in touches) {
        CGPoint location = [touch locationInView:self.view];
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(self.lightsView.frame) - LCLightsExpandedSlopX,
                                          CGRectGetMinY(self.lightsView.frame) - LCLightsExpandedSlopY,
                                          CGRectGetWidth(self.lightsView.frame) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                          CGRectGetHeight(self.lightsView.frame) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
        if (!self.lightsView || self.lightsView.hidden
            || !CGRectContainsPoint(capsuleGround, location)) {
            [self dismissLights];
            break;
        }
    }
    [self raiseWindowForTouch];
}

#pragma mark - Layout and scene settings

- (void)updateVerticalConstraints {
    [self updateVerticalConstraintsAnimated:YES];
}

// The content is full-bleed in every state — small, split and
// full screen alike — with the capsule floating over it. This
// only re-pins the scene view to the window and refreshes the
// controls' visibility; the name is the one callers already use.
- (void)updateVerticalConstraintsAnimated:(BOOL)animated {
    [self.view layoutIfNeeded];
    void (^changes)(void) = ^{
        if (self.isMaximized) {
            self.appSceneVC.shouldSkipDebounceOnce = YES;
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
        }

        // The scene view is pinned to the window's top and
        // bottom in every state, so the pair is built once
        // and left active: tearing it down and rebuilding
        // the same two constraints on every state change
        // only invalidated the layout it then forced.
        if (!self.activatedVerticalConstraints) {
            self.activatedVerticalConstraints = @[
                [self.appSceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
                [self.appSceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
            ];
            [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        }

        [self.view layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.3 animations:changes];
    } else {
        // Initial layout is not animated: a maximized window
        // would otherwise slide in from the top of the screen.
        [UIView performWithoutAnimation:^{
            changes();
            [self.view layoutIfNeeded];
        }];
    }
    [self updateLightsVisibility];
}

// Full screen the guest gets the screen's safe area as its
// periphery insets and the window fills the screen edge to edge.
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets safeAreaInsets = self.view.window.safeAreaInsets;
    settings.peripheryInsets = safeAreaInsets;

    // scale peripheryInsets to match the scale ratio
    settings.peripheryInsets = UIEdgeInsetsMake(settings.peripheryInsets.top/_scaleRatio, settings.peripheryInsets.left/_scaleRatio, settings.peripheryInsets.bottom/_scaleRatio, settings.peripheryInsets.right/_scaleRatio);
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIInterfaceOrientation currentOrientation = UIApp.statusBarOrientation;
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(settings.peripheryInsets, currentOrientation);
    } else {
        settings.safeAreaInsetsPortrait = UIEdgeInsetsMake(settings.peripheryInsets.top, settings.peripheryInsets.left, settings.peripheryInsets.bottom, settings.peripheryInsets.right);
    }

    return UIEdgeInsetsZero;
}

- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    // The host's bounds, not the window's frame: the host
    // is the area windows actually live in, and the two
    // disagreeing (rotation, a host not yet full size) put
    // the maximized window off its own stage. The safe
    // area still goes to the guest as periphery insets.
    [self updateMaximizedSafeAreaWithSettings:settings];
    CGRect hostBounds = self.view.superview ? self.view.superview.bounds : CGRectZero;
    self.view.frame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
}

/// What a windowed guest is told about the screen around it: a
/// floating window's drag strip along its top, which its layout
/// keeps clear so the capsule floats over empty space and the
/// strip never covers its top UI; or, in a half of a split
/// screen, only the status bar or home indicator that half
/// covers — no strip on top of it, so the top half's content
/// starts just below the clock with the capsule floating over
/// that clear space, as zContainer's phone split has it. The
/// halves themselves still fill the screen edge to edge,
/// Dynamic Island area included — only the guest's own layout
/// keeps clear.
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets insets = UIEdgeInsetsZero;
    if (self.snapSlot != 0 && !self.isMaximized) {
        insets = self.view.safeAreaInsets;
    } else if (!self.isMaximized) {
        insets.top = LCWindowTopStripHeight;
    }
    insets = UIEdgeInsetsMake(insets.top/_scaleRatio, insets.left/_scaleRatio, insets.bottom/_scaleRatio, insets.right/_scaleRatio);
    settings.peripheryInsets = insets;
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(insets, UIApp.statusBarOrientation);
    } else {
        settings.safeAreaInsetsPortrait = insets;
    }
}

- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    if (self.isWindowFrameTransitioning || self.isDraggingFloatingWindow) {
        // A restore / maximize / settle animation owns the
        // frame right now — or the finger does, through
        // the drag's transform, with the frame still
        // standing where the drag began. A settings sync
        // arriving mid-flight applies its insets and
        // leaves the frame to the animation's completion,
        // or to the drop that bakes the travel into it;
        // animating the frame to the remembered place
        // under the finger would fight the drag.
        [self applyWindowedInsetsToSettings:settings];
        return;
    }
    if (self.snapSlot != 0 && !self.isMaximized) {
        // A snapped window keeps to its half, as when the screen
        // rotates; the picker in the other half follows.
        self.view.frame = [self snapFrameForSlot:self.snapSlot];
        [self updateWindowCornerMask];
        if (self.splitPickerVC) {
            self.splitPickerVC.view.frame = [self snapFrameForSlot:self.splitPickerSlot];
        }
        [self.view layoutIfNeeded];
        [self applyWindowedInsetsToSettings:settings];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    [self applyWindowedInsetsToSettings:settings];
    if (self.isStashed) {
        // A tucked-away window stays tucked into its side through rotation
        // and settings syncs.
        CGRect stashed = [self stashedFrameIntoLeftSide:self.stashesLeft fromFrame:self.view.frame];
        [UIView animateWithDuration:0.3 animations:^{
            self.view.frame = stashed;
        }];
        return;
    }
    // Back where it floated, by travel ratio, wholly on
    // screen — no out-of-bounds allowance: a window the
    // settings sync places is never parked off the edge.
    CGRect frame = [self lc_floatingFrameFromOriginalFrame];
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.3 animations:^{
        self.view.frame = frame;
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:frame];
    }];
}

- (void)updateOriginalFrame {
    // A maximized or snapped window keeps where it last floated.
    if (_isMaximized || self.snapSlot != 0 || self.isStashed) return;
    if (!self.view.superview || CGRectIsEmpty(self.view.superview.bounds)) return;
    // Clamped first, then stored as travel ratios, so the
    // remembered frame is always one that fits on screen.
    self.originalFrame = [self lc_originalFrameForFloatingFrame:self.view.frame];
}

@end
