// Lucent: a Liquid Glass look for iOS 15 - 17 (Dopamine rootless / roothide).
//
//  - App icons: every app's icon is restyled on the device (Default with a glass
//    edge, Dark, Clear light/dark, Tinted light/dark), like iOS 26/27's icon
//    customisation. See LGIconStyler.c.
//  - Glass panels: SpringBoard's frosted materials (dock, folders, Control
//    Center, notifications, widgets, menus) get a light edge, a top sheen and
//    a tint, and the iOS 27-style Liquid Glass slider makes them clearer or
//    more frosted.
//  - Apps (optional): rounded menus, alerts and popovers in apps get the same
//    glass edge.
//
// Everything that touches private SpringBoard API checks that the API exists,
// with the expected signature, before using it.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import "LGIconStyler.h"

#define kDomain  @"com.lucent.prefs"
#define kChanged "com.lucent.prefs/changed"

// ---------------------------------------------------------------- settings ---

enum { LGAreaUnknown = 0, LGAreaDock, LGAreaFolder, LGAreaCC, LGAreaNotif, LGAreaWidget, LGAreaMenu, LGAreaOther, LGAreaApp, LGAreaSkip };

static BOOL  gEnabled = YES;
static float gGlass = 0.5f;          // iOS 27 slider: 0 = More Clear, 0.5 = Default, 1 = More Tinted
static float gHighlights = 0.7f;     // strength of edge light and sheen
static BOOL  gAreaOn[LGAreaSkip + 1];
static int   gIconStyle = LG_DEFAULT;
static float gTint[3] = { 0.25f, 0.55f, 1.0f };
static BOOL  gIconGlass = YES;       // glass edge on icons
static BOOL  gIconsOn = YES;
static BOOL  gIsSpringBoard = NO;
static float gWidgetClear = 0.25f;   // widget transparency, 0 = solid

static NSDictionary *TintColors(void) {
    return @{ @"blue": @[@0.25, @0.55, @1.0],  @"purple": @[@0.62, @0.42, @1.0], @"pink": @[@1.0, @0.38, @0.62],
              @"red": @[@1.0, @0.33, @0.30],   @"orange": @[@1.0, @0.60, @0.20], @"yellow": @[@1.0, @0.82, @0.20],
              @"green": @[@0.30, @0.82, @0.40], @"mint": @[@0.30, @0.88, @0.78],  @"teal": @[@0.25, @0.75, @0.90],
              @"graphite": @[@0.62, @0.64, @0.68] };
}

static BOOL PBool(NSDictionary *p, NSString *k, BOOL d) { id v = p[k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : d; }
static float PFloat(NSDictionary *p, NSString *k, float d) { id v = p[k]; return [v respondsToSelector:@selector(floatValue)] ? [v floatValue] : d; }

static void LoadPrefs(void) {
    NSDictionary *p = [[[NSUserDefaults alloc] initWithSuiteName:kDomain] dictionaryRepresentation] ?: @{};
    gEnabled    = PBool(p, @"enabled", YES);
    gGlass      = fminf(fmaxf(PFloat(p, @"glass", 50) / 100.f, 0), 1);
    gHighlights = fminf(fmaxf(PFloat(p, @"highlights", 70) / 100.f, 0), 1);
    gAreaOn[LGAreaDock]   = PBool(p, @"dock", YES);
    gAreaOn[LGAreaFolder] = PBool(p, @"folders", YES);
    gAreaOn[LGAreaCC]     = PBool(p, @"controlCenter", YES);
    gAreaOn[LGAreaNotif]  = PBool(p, @"notifications", YES);
    gAreaOn[LGAreaWidget] = PBool(p, @"widgets", YES);
    gAreaOn[LGAreaMenu]   = PBool(p, @"menus", YES);
    gAreaOn[LGAreaOther]  = PBool(p, @"otherPanels", YES);
    gAreaOn[LGAreaApp]    = PBool(p, @"apps", YES);
    gIconsOn   = PBool(p, @"icons", YES);
    gWidgetClear = fminf(fmaxf(PFloat(p, @"widgetClear", 25) / 100.f, 0), 0.7f);
    gIconStyle = (int)PFloat(p, @"iconStyle", LG_DEFAULT);
    if (gIconStyle < LG_DEFAULT || gIconStyle > LG_TINT_DARK) gIconStyle = LG_DEFAULT;
    gIconGlass = PBool(p, @"iconGlass", YES);
    NSArray *t = TintColors()[[p[@"tint"] isKindOfClass:NSString.class] ? p[@"tint"] : @"blue"] ?: TintColors()[@"blue"];
    for (int i = 0; i < 3; i++) gTint[i] = [t[i] floatValue];
}

// ------------------------------------------------------------- glass decor ---

static char kDecorKey, kAreaKey;

// Which part of the system a material view belongs to, from its ancestors' class names.
static int AreaForView(UIView *v) {
    if (!gIsSpringBoard) return LGAreaApp;
    int depth = 0;
    for (UIView *s = v; s && depth < 14; s = s.superview, depth++) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"Dock"]) return LGAreaDock;
        if ([n containsString:@"Folder"]) return LGAreaFolder;
        if ([n hasPrefix:@"CCUI"] || [n containsString:@"ControlCenter"]) return LGAreaCC;
        if ([n hasPrefix:@"NCNotification"] || [n hasPrefix:@"PLPlatter"] || [n containsString:@"Banner"] ||
            [n hasPrefix:@"NCNotificationList"]) return LGAreaNotif;
        if ([n containsString:@"Widget"] || [n hasPrefix:@"WG"] || [n hasPrefix:@"CHUIS"]) return LGAreaWidget;
        if ([n containsString:@"ContextMenu"] || [n containsString:@"PreviewPlatter"] || [n containsString:@"ShortcutItem"]) return LGAreaMenu;
    }
    return LGAreaOther;
}

static CGFloat CornerRadiusFor(UIView *v) {
    CGFloat r = v.layer.cornerRadius;
    if (r <= 0 && [v respondsToSelector:@selector(_continuousCornerRadius)])
        r = ((CGFloat (*)(id, SEL))objc_msgSend)(v, @selector(_continuousCornerRadius));
    // Often the rounding (and clipping) is on a parent of the same size.
    UIView *s = v.superview;
    for (int i = 0; r <= 0 && s && i < 3; i++, s = s.superview) {
        if (fabs(s.bounds.size.width - v.bounds.size.width) > 2 || fabs(s.bounds.size.height - v.bounds.size.height) > 2) break;
        r = s.layer.cornerRadius;
    }
    return r;
}

static void RemoveDecor(UIView *v) {
    CALayer *d = objc_getAssociatedObject(v, &kDecorKey);
    if (d) { [d removeFromSuperlayer]; objc_setAssociatedObject(v, &kDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
}

// Draws (or updates) one glass shape: `frame` in `host`'s coordinates, rounded by
// `radius`, inserted below `below` or above `above` (else on top). The layers are
// kept on `owner` under `key`.
static void ApplyDecor(UIView *owner, const void *key, CALayer *host, CGRect frame, CGFloat radius,
                       CALayer *below, CALayer *above, BOOL overContent) {
    CALayer *decor = objc_getAssociatedObject(owner, key);
    if (decor && ![decor.name isEqualToString:@"LucentGlass"]) {   // was drawn along an outline before
        [decor removeFromSuperlayer]; decor = nil;
    }
    CALayer *tint, *rimMask; CAGradientLayer *sheen, *rimLayer;
    if (!decor) {
        decor = [CALayer layer];
        decor.name = @"LucentGlass";
        decor.allowsGroupOpacity = NO;
        tint = [CALayer layer];
        sheen = [CAGradientLayer layer];
        rimLayer = [CAGradientLayer layer];
        // The edge line is the border of a mask layer, so its corners use exactly
        // the same (continuous) rounding as the system view it sits on. A
        // separately drawn path has differently shaped corners on very round
        // shapes like the dock, and the real edge then pokes out behind it.
        rimMask = [CALayer layer];
        rimMask.backgroundColor = UIColor.clearColor.CGColor;
        rimMask.borderColor = UIColor.blackColor.CGColor;
        if (@available(iOS 13.0, *)) rimMask.cornerCurve = kCACornerCurveContinuous;
        rimLayer.mask = rimMask;
        rimLayer.startPoint = CGPointMake(0, 0); rimLayer.endPoint = CGPointMake(1, 1);
        sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 0.55);
        for (CALayer *l in @[tint, sheen]) { l.masksToBounds = YES; if (@available(iOS 13.0, *)) l.cornerCurve = kCACornerCurveContinuous; }
        [decor addSublayer:tint]; [decor addSublayer:sheen]; [decor addSublayer:rimLayer];
        objc_setAssociatedObject(owner, key, decor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        tint = decor.sublayers[0]; sheen = (CAGradientLayer *)decor.sublayers[1]; rimLayer = (CAGradientLayer *)decor.sublayers[2];
        rimMask = rimLayer.mask;
    }

    // Keep it at the right place in the layer order.
    NSArray *subs = host.sublayers;
    NSUInteger mine = [subs indexOfObject:decor];
    BOOL placed = decor.superlayer == host;
    if (placed && below && below.superlayer == host && mine > [subs indexOfObject:below]) placed = NO;
    if (placed && above && above.superlayer == host && mine < [subs indexOfObject:above]) placed = NO;
    if (!placed) {
        [decor removeFromSuperlayer];
        if (below && below.superlayer == host) [host insertSublayer:decor below:below];
        else if (above && above.superlayer == host) [host insertSublayer:decor above:above];
        else [host addSublayer:decor];
    }

    BOOL dark = owner.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    float tintAlpha = gGlass > 0.5f ? (gGlass - 0.5f) / 0.5f * (dark ? 0.45f : 0.55f) : 0;
    if (overContent) tintAlpha = 0;   // on top of menu rows: never wash out their text
    float hi = gHighlights;
    CGRect b = { CGPointZero, frame.size };

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    decor.frame = frame;
    tint.frame = b; sheen.frame = b; rimLayer.frame = b; rimMask.frame = b;
    tint.cornerRadius = radius; sheen.cornerRadius = radius;
    tint.backgroundColor = (dark ? [UIColor colorWithWhite:0.08 alpha:tintAlpha] : [UIColor colorWithWhite:1 alpha:tintAlpha]).CGColor;
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:(dark ? 0.10 : 0.18) * hi * (overContent ? 0.5 : 1)].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    rimLayer.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.75 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.12 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.08 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.45 * hi].CGColor];
    rimLayer.locations = @[@0, @0.42, @0.62, @1];
    CGFloat lw = 1.1;
    rimMask.borderWidth = lw;
    rimMask.cornerRadius = radius;
    [CATransaction commit];
}

// Glass along a custom outline (a mask shape), for menus whose shape is not a
// rounded rectangle, like the Paste/Select menu with its pointer arrow. Edge
// light and a faint sheen only: it is drawn over the menu's rows.
static void ApplyPathDecor(UIView *owner, const void *key, CALayer *host, CGRect frame, CGPathRef path, CALayer *above) {
    CALayer *decor = objc_getAssociatedObject(owner, key);
    if (decor && ![decor.name isEqualToString:@"LucentGlassPath"]) { [decor removeFromSuperlayer]; decor = nil; }
    CAGradientLayer *sheen, *rim; CAShapeLayer *fillMask, *strokeMask;
    if (!decor) {
        decor = [CALayer layer];
        decor.name = @"LucentGlassPath";
        sheen = [CAGradientLayer layer]; rim = [CAGradientLayer layer];
        fillMask = [CAShapeLayer layer]; strokeMask = [CAShapeLayer layer];
        fillMask.fillColor = UIColor.blackColor.CGColor;
        strokeMask.fillColor = UIColor.clearColor.CGColor;
        strokeMask.strokeColor = UIColor.blackColor.CGColor;
        sheen.mask = fillMask; rim.mask = strokeMask;
        sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 0.55);
        rim.startPoint = CGPointMake(0, 0); rim.endPoint = CGPointMake(1, 1);
        [decor addSublayer:sheen]; [decor addSublayer:rim];
        objc_setAssociatedObject(owner, key, decor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        sheen = (CAGradientLayer *)decor.sublayers[0]; rim = (CAGradientLayer *)decor.sublayers[1];
        fillMask = (CAShapeLayer *)sheen.mask; strokeMask = (CAShapeLayer *)rim.mask;
    }
    if (decor.superlayer != host || (above && above.superlayer == host && [host.sublayers indexOfObject:decor] < [host.sublayers indexOfObject:above])) {
        [decor removeFromSuperlayer];
        if (above && above.superlayer == host) [host insertSublayer:decor above:above]; else [host addSublayer:decor];
    }
    BOOL dark = owner.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    float hi = gHighlights;
    CGRect b = { CGPointZero, frame.size };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    decor.frame = frame;
    sheen.frame = b; rim.frame = b; fillMask.frame = b; strokeMask.frame = b;
    fillMask.path = path; strokeMask.path = path;
    strokeMask.lineWidth = 2.2;   // the outer half is cut off by the menu's own mask
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:(dark ? 0.05 : 0.09) * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    rim.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.75 * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.12 * hi].CGColor,
                   (id)[UIColor colorWithWhite:1 alpha:0.08 * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.45 * hi].CGColor];
    rim.locations = @[@0, @0.42, @0.62, @1];
    [CATransaction commit];
}

// A shape mask (CAShapeLayer with a path) on this view's layer or its mask view.
static CAShapeLayer *ShapeMaskOf(UIView *v) {
    CALayer *m = v.layer.mask;
    if (!m && v.maskView) m = v.maskView.layer;
    if ([m isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)m).path) return (CAShapeLayer *)m;
    for (CALayer *sub in m.sublayers)   // sometimes the shape is one level down
        if ([sub isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)sub).path) return (CAShapeLayer *)sub;
    return nil;
}

static BOOL InCCContainer(UIView *v);   // Control Center section below

// Glass on a material view itself. `below`: insert under this layer (content).
static void UpdateDecor(UIView *v, CALayer *below) {
    if (!v.window) return;
    NSNumber *areaN = objc_getAssociatedObject(v, &kAreaKey);
    if (!areaN) { areaN = @(AreaForView(v)); objc_setAssociatedObject(v, &kAreaKey, areaN, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    int area = areaN.intValue;

    // The dock is several stacked materials of slightly different sizes;
    // decorating each of them draws overlapping shapes. The dock gets exactly
    // one glass shape from the SBDockView hook instead.
    if (area == LGAreaDock) { RemoveDecor(v); return; }
    if (area == LGAreaCC && InCCContainer(v)) { RemoveDecor(v); return; }

    CGRect b = v.bounds;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat radius = CornerRadiusFor(v);

    // Menus (long-press menus, Paste/Select menus, many popovers) have a square
    // blur, rounded by a container further up that clips it. Draw the glass in
    // that container's shape, directly above the branch holding the blur.
    if (radius < 6) {
        UIView *child = v;
        for (UIView *anc = v.superview; anc && anc != v.window; child = anc, anc = anc.superview) {
            if (child != v && [child.superview isKindOfClass:UIWindow.class]) break;
            CGFloat r = anc.layer.cornerRadius;
            CGRect ab = anc.bounds;
            BOOL clips = anc.clipsToBounds || anc.layer.masksToBounds || anc.layer.mask;
            CGRect vf = [v convertRect:v.bounds toView:anc];
            CGRect inter = CGRectIntersection(vf, ab);
            BOOL covers = ab.size.width * ab.size.height > 0 &&
                          inter.size.width * inter.size.height >= 0.85 * ab.size.width * ab.size.height;
            if (clips && r >= 6 && covers) {
                BOOL fs = ab.size.width >= screen.width * 0.9 && ab.size.height >= screen.height * 0.6;
                if (gEnabled && gAreaOn[area] && !fs && ab.size.width >= 24 && ab.size.height >= 24) {
                    ApplyDecor(v, &kDecorKey, anc.layer, ab, MIN(r, MIN(ab.size.width, ab.size.height) / 2), nil, child.layer, YES);
                    return;
                }
                break;
            }
            if (!covers) break;   // the blur is only part of this view: stop looking
            if ([anc isKindOfClass:UIWindow.class]) break;
        }
    }
    // Shaped by a mask outline (the blur itself or a container it covers).
    if (radius < 6 && gEnabled && gAreaOn[area]) {
        UIView *child = nil;
        for (UIView *t = v; t && ![t isKindOfClass:UIWindow.class]; child = t, t = t.superview) {
            if (t != v) {
                CGRect vf = [v convertRect:v.bounds toView:t], tb = t.bounds, inter = CGRectIntersection(vf, tb);
                if (!(tb.size.width * tb.size.height > 0 && inter.size.width * inter.size.height >= 0.85 * tb.size.width * tb.size.height)) break;
            }
            CAShapeLayer *shape = ShapeMaskOf(t);
            if (!shape) continue;
            CGRect sb = t.bounds;
            BOOL fs = sb.size.width >= screen.width * 0.9 && sb.size.height >= screen.height * 0.6;
            if (fs || sb.size.width < 24 || sb.size.height < 24) break;
            // The mask's frame is in t's coordinates; draw in t (above the blur's
            // branch), or inside the blur itself when the mask is its own.
            CALayer *host = t.layer;
            CALayer *above = (t == v) ? nil : child.layer;
            if (t == v) above = nil;
            ApplyPathDecor(v, &kDecorKey, host, shape.frame, shape.path, above);
            if (t == v) {   // inside the blur: keep it under the content
                CALayer *d = objc_getAssociatedObject(v, &kDecorKey);
                if (below && below.superlayer == host && d) { [d removeFromSuperlayer]; [host insertSublayer:d below:below]; }
            }
            return;
        }
    }
    BOOL fullScreen = b.size.width >= screen.width * 0.9 && b.size.height >= screen.height * 0.6;
    BOOL ok = gEnabled && gAreaOn[area] && !fullScreen && radius >= 6 && b.size.width >= 24 && b.size.height >= 24;
    if (area == LGAreaApp && radius < 8) ok = NO;   // only rounded menus, alerts, popovers in apps
    if (!ok) { RemoveDecor(v); return; }

    ApplyDecor(v, &kDecorKey, v.layer, b, radius, below, nil, NO);
}

// ------------------------------------------------------------------- dock ---

static char kDockDecorKey;

static BOOL IsMaterial(UIView *v) {
    static Class mt, wp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mt = objc_getClass("MTMaterialView"); wp = objc_getClass("SBWallpaperEffectView"); });
    return (mt && [v isKindOfClass:mt]) || (wp && [v isKindOfClass:wp]) || [v isKindOfClass:UIVisualEffectView.class];
}

// The frosted view that is actually visible as the dock: the largest visible
// material inside SBDockView (searched a few levels down).
static void FindLargestMaterial(UIView *v, int depth, UIView **best, CGFloat *bestArea) {
    for (UIView *s in v.subviews) {
        if (s.hidden || s.alpha < 0.01) continue;
        if (IsMaterial(s)) {
            CGFloat area = s.bounds.size.width * s.bounds.size.height;
            if (area > *bestArea) { *bestArea = area; *best = s; }
        }
        if (depth > 0) FindLargestMaterial(s, depth - 1, best, bestArea);
    }
}

static UIView *DockBackground(UIView *dock) {
    UIView *best = nil; CGFloat area = 0;
    FindLargestMaterial(dock, 5, &best, &area);
    if (best && best.bounds.size.width >= 100) return best;
    @try { id v = [dock valueForKey:@"backgroundView"]; if ([v isKindOfClass:UIView.class] && [v isDescendantOfView:dock]) return v; }
    @catch (NSException *e) {}
    return nil;
}

// The dock is built from more than one background layer (frosted views of
// slightly different frames). With glass on, Lucent keeps exactly one: the
// largest material gets the glass, and the dock's other background layers are
// hidden with an empty mask (not alpha or hidden, which SpringBoard animates).
static char kDockHiddenKey;
static CALayer *EmptyMask(void) { CALayer *m = [CALayer layer]; m.name = @"LucentHide"; return m; }

static void CollectDockBackgrounds(UIView *v, int depth, NSMutableArray *out) {
    for (UIView *s in v.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"Icon"]) continue;   // the icons themselves
        BOOL background = IsMaterial(s) || [n containsString:@"Background"] || [n containsString:@"Platter"] ||
                          [n containsString:@"Highlight"] || [n containsString:@"Shadow"] || [n containsString:@"Effect"];
        if (background) [out addObject:s];
        else if (depth > 0) CollectDockBackgrounds(s, depth - 1, out);
    }
}

static void RestoreDockBackgrounds(UIView *dock) {
    NSHashTable *hidden = objc_getAssociatedObject(dock, &kDockHiddenKey);
    for (UIView *v in hidden.allObjects) if ([v.layer.mask.name isEqualToString:@"LucentHide"]) v.layer.mask = nil;
    objc_setAssociatedObject(dock, &kDockHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DecorateDock(UIView *dock) {
    UIView *bg = dock.window ? DockBackground(dock) : nil;
    CALayer *decor = objc_getAssociatedObject(dock, &kDockDecorKey);
    if (!bg || !gEnabled || !gAreaOn[LGAreaDock]) {
        if (decor) { [decor removeFromSuperlayer]; objc_setAssociatedObject(dock, &kDockDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        RestoreDockBackgrounds(dock);
        return;
    }
    // Hide every other background layer of the dock, so only one shape shows.
    NSMutableArray *backgrounds = [NSMutableArray array];
    CollectDockBackgrounds(dock, 3, backgrounds);
    NSHashTable *hidden = objc_getAssociatedObject(dock, &kDockHiddenKey);
    if (!hidden) { hidden = [NSHashTable weakObjectsHashTable]; objc_setAssociatedObject(dock, &kDockHiddenKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    for (UIView *v in backgrounds) {
        if (v == bg || [bg isDescendantOfView:v] || [v isDescendantOfView:bg]) continue;
        if (!v.layer.mask) { v.layer.mask = EmptyMask(); [hidden addObject:v]; }
    }
    // The kept one must not be masked by an earlier pass.
    for (UIView *v = bg; v && v != dock; v = v.superview)
        if ([v.layer.mask.name isEqualToString:@"LucentHide"]) v.layer.mask = nil;

    // Rounded (floating dock on Face ID iPhones) or square (full width).
    CGFloat radius = CornerRadiusFor(bg);
    radius = MIN(radius, MIN(bg.bounds.size.width, bg.bounds.size.height) / 2);
    // Drawn inside the kept material, on top of its blur, so it has exactly its
    // shape and moves with it.
    ApplyDecor(dock, &kDockDecorKey, bg.layer, bg.bounds, radius, nil, nil, NO);
}

// --------------------------------------------------------- control center ---

// Every Control Center module sits in a rounded container. Decorating the
// container (not the module's own background, which differs per module: the
// music module draws its own) gives every module exactly one glass edge.
static char kCCDecorKey;
static Class gCCContainerClass;

static BOOL InCCContainer(UIView *v) {
    if (!gCCContainerClass) return NO;
    for (UIView *s = v; s; s = s.superview) if ([s isKindOfClass:gCCContainerClass]) return YES;
    return NO;
}

static void DecorateCCModule(UIView *container) {
    CGRect b = container.bounds;
    CGFloat radius = CornerRadiusFor(container);
    for (UIView *s in container.subviews)   // rounding may be on a full-size child
        if (radius <= 0 && fabs(s.bounds.size.width - b.size.width) < 2 && fabs(s.bounds.size.height - b.size.height) < 2)
            radius = CornerRadiusFor(s);
    CGSize screen = UIScreen.mainScreen.bounds.size;
    BOOL ok = container.window && gEnabled && gAreaOn[LGAreaCC] && radius >= 6 && b.size.width >= 30 && b.size.height >= 30 &&
              !(b.size.width >= screen.width * 0.9 && b.size.height >= screen.height * 0.6);
    if (!ok) {
        CALayer *d = objc_getAssociatedObject(container, &kCCDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(container, &kCCDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    // Directly above the module's background (its largest material child), below
    // its buttons and text; on top if the background isn't a direct child.
    UIView *material = nil; CGFloat best = 0;
    for (UIView *s in container.subviews)
        if (IsMaterial(s) && s.bounds.size.width * s.bounds.size.height > best) { best = s.bounds.size.width * s.bounds.size.height; material = s; }
    ApplyDecor(container, &kCCDecorKey, container.layer, b, MIN(radius, MIN(b.size.width, b.size.height) / 2), nil, material.layer, NO);
}

// ---------------------------------------------------------------- widgets ---

static char kWidgetDecorKey, kWidgetBlurKey, kWidgetContentKey, kWidgetAlphaKey;

// The widget's content: the outermost view inside the icon view that covers the
// widget's frame. Its corner radius is the widget's.
static UIView *WidgetContent(UIView *iconView, CGRect rect, UIView *skip, CGFloat *radius) {
    NSMutableArray *queue = [NSMutableArray arrayWithArray:iconView.subviews];
    UIView *found = nil;
    for (int level = 0; level < 4 && queue.count && !found; level++) {
        NSMutableArray *next = [NSMutableArray array];
        for (UIView *s in queue) {
            if (s == skip) continue;
            CGRect f = [s.superview convertRect:s.frame toView:iconView];
            if (fabs(f.size.width - rect.size.width) < 4 && fabs(f.size.height - rect.size.height) < 4) { found = s; break; }
            [next addObjectsFromArray:s.subviews];
        }
        queue = next;
    }
    *radius = 0;
    // The rounding may be on the content view or a little deeper.
    for (UIView *v = found; v && *radius <= 0; v = v.subviews.firstObject) {
        if (v.layer.cornerRadius > 4) *radius = v.layer.cornerRadius;
        if (!CGSizeEqualToSize(v.bounds.size, found.bounds.size)) break;
    }
    if (*radius <= 0) *radius = MIN(22, MIN(rect.size.width, rect.size.height) / 2);
    return found;
}

static char kWidgetRetryKey;
static void RetryWidgetLater(UIView *iconView) {
    int tries = [objc_getAssociatedObject(iconView, &kWidgetRetryKey) intValue];
    if (tries >= 8) return;
    objc_setAssociatedObject(iconView, &kWidgetRetryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakView = iconView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * (tries + 1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakView setNeedsLayout];
    });
}

static void DecorateWidget(UIView *iconView) {
    id icon = [iconView respondsToSelector:@selector(icon)] ? [iconView performSelector:@selector(icon)] : nil;
    BOOL isWidget = icon && [NSStringFromClass([icon class]) containsString:@"Widget"];
    UIVisualEffectView *blur = objc_getAssociatedObject(iconView, &kWidgetBlurKey);
    UIView *content = objc_getAssociatedObject(iconView, &kWidgetContentKey);
    NSNumber *setAlpha = objc_getAssociatedObject(iconView, &kWidgetAlphaKey);

    if (isWidget && !iconView.window) return;   // decorated when it reaches the screen (didMoveToWindow)
    if (!isWidget || !gEnabled || !gAreaOn[LGAreaWidget]) {
        CALayer *d = objc_getAssociatedObject(iconView, &kWidgetDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(iconView, &kWidgetDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [blur removeFromSuperview]; objc_setAssociatedObject(iconView, &kWidgetBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (content && setAlpha && fabs(content.alpha - setAlpha.doubleValue) < 0.001) content.alpha = 1;
        objc_setAssociatedObject(iconView, &kWidgetAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    CGRect rect = iconView.bounds;
    if ([iconView respondsToSelector:@selector(iconImageFrame)])
        rect = ((CGRect (*)(id, SEL))objc_msgSend)(iconView, @selector(iconImageFrame));
    CGFloat radius;
    content = rect.size.width >= 40 && rect.size.height >= 40 ? WidgetContent(iconView, rect, blur, &radius) : nil;
    if (!content) {
        // Widgets are often laid out before they are sized or their content has
        // loaded, and may not be laid out again for a while: look again shortly.
        RetryWidgetLater(iconView);
        if (rect.size.width < 40 || rect.size.height < 40) return;
        radius = MIN(22, MIN(rect.size.width, rect.size.height) / 2);
    }
    objc_setAssociatedObject(iconView, &kWidgetContentKey, content, OBJC_ASSOCIATION_ASSIGN);

    // Transparency: the widget is drawn see-through over a blur, like the
    // clear widgets of iOS 26/27. Only while SpringBoard shows the widget
    // normally (alpha 1, or the value set here), never during drags or edits.
    float target = 1 - gWidgetClear;
    if (content && gWidgetClear > 0.01f) {
        if (!blur) {
            blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
            blur.userInteractionEnabled = NO;
            blur.clipsToBounds = YES;
            if (@available(iOS 13.0, *)) blur.layer.cornerCurve = kCACornerCurveContinuous;
            objc_setAssociatedObject(iconView, &kWidgetBlurKey, blur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (blur.superview != content.superview) [content.superview insertSubview:blur belowSubview:content];
        blur.frame = content.frame;
        blur.layer.cornerRadius = radius;
        BOOL normal = content.alpha > 0.99 || (setAlpha && fabs(content.alpha - setAlpha.doubleValue) < 0.001);
        if (normal && fabs(content.alpha - target) > 0.001) content.alpha = target;
        if (normal) objc_setAssociatedObject(iconView, &kWidgetAlphaKey, @(target), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        blur.hidden = !normal || content.hidden;
    } else {
        [blur removeFromSuperview]; objc_setAssociatedObject(iconView, &kWidgetBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (content && setAlpha && fabs(content.alpha - setAlpha.doubleValue) < 0.001) content.alpha = 1;
        objc_setAssociatedObject(iconView, &kWidgetAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // Glass edge and sheen on top of the widget.
    ApplyDecor(iconView, &kWidgetDecorKey, iconView.layer, rect, radius, nil, nil, NO);
}

// Re-applies after a settings change: walks the view tree of every window.
static void Refresh(UIView *v) {
    for (UIView *s in v.subviews) Refresh(s);
    NSString *n = NSStringFromClass(v.class);
    if (IsMaterial(v) || [n containsString:@"DockView"] || [n isEqualToString:@"SBIconView"] || [n hasPrefix:@"CCUIContentModule"]) [v setNeedsLayout];
}

static void RefreshAll(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows) Refresh(w);
}

// ------------------------------------------------------------------- hooks ---

@interface MTMaterialView : UIView
- (void)setWeighting:(double)weighting;
@end
@interface SBWallpaperEffectView : UIView
@end
@interface SBDockView : UIView
@end
@interface SBIconView : UIView
@end
@interface CCUIContentModuleContentContainerView : UIView
@end

%group SBMaterials

%hook MTMaterialView

- (void)layoutSubviews {
    %orig;
    UpdateDecor(self, nil);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // re-detect area
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

// More Clear: scale down how strong the system material is drawn. Scaling (not
// replacing) keeps SpringBoard's own fade-in animations working.
- (void)setWeighting:(double)weighting {
    if (gEnabled && gGlass < 0.5f) {
        NSNumber *a = objc_getAssociatedObject(self, &kAreaKey);
        int area = a ? a.intValue : (self.window ? AreaForView(self) : LGAreaUnknown);
        // Not the dock: thinning its stacked materials shows them as separate shapes.
        if (area != LGAreaDock && (area == LGAreaUnknown || gAreaOn[area])) weighting *= 0.35 + 0.65 * (gGlass / 0.5);
    }
    %orig(weighting);
}

%end

%end

// SpringBoard's other frosted background (blurred wallpaper), used for the dock
// and folder icons on some devices.
%group SBWallpaperEffect

%hook SBWallpaperEffectView

- (void)layoutSubviews {
    %orig;
    UpdateDecor(self, nil);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self setNeedsLayout];
}

%end

%end

%group Dock

%hook SBDockView

- (void)layoutSubviews {
    %orig;
    DecorateDock(self);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

%end

%end

%group ControlCenter

%hook CCUIContentModuleContentContainerView

- (void)layoutSubviews {
    %orig;
    DecorateCCModule(self);
}

- (void)didMoveToWindow {
    %orig;
    [self setNeedsLayout];
}

%end

%end

%group Widgets

%hook SBIconView

- (void)layoutSubviews {
    %orig;
    DecorateWidget(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        objc_setAssociatedObject(self, &kWidgetRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self setNeedsLayout];
    }
}

%end

%end

// A blur either through the public effect, or through the private list of
// background effects that UIKit uses for its own menus.
static BOOL IsBlurView(UIVisualEffectView *v) {
    if ([v.effect isKindOfClass:UIBlurEffect.class]) return YES;
    SEL sel = NSSelectorFromString(@"backgroundEffects");
    if ([v respondsToSelector:sel]) {
        id list = ((id (*)(id, SEL))objc_msgSend)(v, sel);
        if ([list isKindOfClass:NSArray.class])
            for (id e in (NSArray *)list) if ([e isKindOfClass:UIBlurEffect.class]) return YES;
    }
    return NO;
}

%group Effects

%hook UIVisualEffectView

- (void)layoutSubviews {
    %orig;
    if (IsBlurView(self)) UpdateDecor(self, self.contentView.layer);
    else RemoveDecor(self);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

%end

%end

// ------------------------------------------------------------------- icons ---

// -[SBIcon generateIconImageWithInfo:] (iOS 13 - 17). Its argument is this
// struct; the hook is only installed when the method's type encoding says so.
typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } LGIconImageInfo;
typedef UIImage *(*LGGenerateFn)(id, SEL, LGIconImageInfo);

static __thread int gIconDepth = 0;   // a subclass calling super must not restyle twice

static UIImage *StyleIconImage(UIImage *image, CGFloat cornerRadius) {
    CGImageRef src = image.CGImage;
    if (!src) return image;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (w < 16 || h < 16 || w > 2048 || h > 2048) return image;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
    CGColorSpaceRelease(cs);
    if (!ctx) return image;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), src);
    uint8_t *data = CGBitmapContextGetData(ctx);
    if (data) {
        lg_params p = { gIconStyle, { gTint[0], gTint[1], gTint[2] }, gIconGlass ? 0.55f + 0.45f * gHighlights : 0,
                        cornerRadius > 0 ? (float)(cornerRadius * image.scale / w) : 0.225f };
        // CG memory is top row first, which is what the styler expects.
        lg_style_icon(data, (int)w, (int)h, CGBitmapContextGetBytesPerRow(ctx), &p);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!out) return image;
    UIImage *result = [UIImage imageWithCGImage:out scale:image.scale orientation:image.imageOrientation];
    CGImageRelease(out);
    return result ?: image;
}

static BOOL ShouldStyleIcon(id icon) {
    if (!gEnabled || !gIconsOn) return NO;
    if (gIconStyle == LG_DEFAULT && !gIconGlass) return NO;
    NSString *n = NSStringFromClass([icon class]);
    // Folders are drawn from their apps' icons; widgets are not icons.
    return ![n containsString:@"Folder"] && ![n containsString:@"Widget"];
}

static void HookGenerateIconImage(Class cls) {
    SEL sel = NSSelectorFromString(@"generateIconImageWithInfo:");
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    Method m = NULL;
    for (unsigned int i = 0; i < count; i++) if (method_getName(list[i]) == sel) { m = list[i]; break; }
    free(list);
    if (!m) return;   // inherits it: the superclass's hook covers it

    const char *types = method_getTypeEncoding(m);
    if (!types || types[0] != '@' || !strstr(types, "={CGSize=dd}dd}")) {
        NSLog(@"[Lucent] %@ generateIconImageWithInfo: has an unexpected signature (%s); icons left alone", cls, types);
        return;
    }
    __block LGGenerateFn orig = NULL;
    IMP replacement = imp_implementationWithBlock(^UIImage *(id self, LGIconImageInfo info) {
        gIconDepth++;
        UIImage *img = orig(self, sel, info);
        gIconDepth--;
        if (gIconDepth == 0 && img && ShouldStyleIcon(self)) img = StyleIconImage(img, info.continuousCornerRadius);
        return img;
    });
    orig = (LGGenerateFn)method_setImplementation(m, replacement);
}

static void HookIcons(void) {
    Class base = objc_getClass("SBIcon");
    if (!base) return;
    int n = objc_getClassList(NULL, 0);
    Class *classes = (Class *)malloc(sizeof(Class) * n);
    n = objc_getClassList(classes, n);
    for (int i = 0; i < n; i++) {
        for (Class c = classes[i]; c; c = class_getSuperclass(c))
            if (c == base) { HookGenerateIconImage(classes[i]); break; }
    }
    free(classes);
}

// ------------------------------------------------------------------- setup ---

%ctor {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        BOOL isApp = [NSBundle.mainBundle.bundlePath hasSuffix:@".app"];
        if (!gIsSpringBoard && !isApp) return;

        LoadPrefs();

        // Respring on request from the settings page: Settings itself may not
        // restart SpringBoard, but SpringBoard can restart itself.
        if (gIsSpringBoard) {
            int respringToken;
            notify_register_dispatch("com.lucent.respring", &respringToken, dispatch_get_main_queue(), ^(int t) {
                UIApplication *app = UIApplication.sharedApplication;
                SEL relaunch = NSSelectorFromString(@"_relaunchSpringBoardNow");
                if ([app respondsToSelector:relaunch]) { ((void (*)(id, SEL))objc_msgSend)(app, relaunch); return; }
                Class actionClass = NSClassFromString(@"SBSRelaunchAction"), serviceClass = NSClassFromString(@"FBSSystemService");
                id action = actionClass ? ((id (*)(Class, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)(
                    actionClass, NSSelectorFromString(@"actionWithReason:options:targetURL:"), @"RestartRenderServer", 4, nil) : nil;
                id service = serviceClass ? ((id (*)(Class, SEL))objc_msgSend)(serviceClass, NSSelectorFromString(@"sharedService")) : nil;
                if (action && service)
                    ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, NSSelectorFromString(@"sendActions:withResult:"), [NSSet setWithObject:action], nil);
            });
        }

        if (!gEnabled) return;   // nothing is hooked; switching on needs a respring / app relaunch

        if (!gIsSpringBoard && !gAreaOn[LGAreaApp]) return;   // apps: only for glass menus
        if (gIsSpringBoard) {
            if (objc_getClass("MTMaterialView")) %init(SBMaterials);
            if (objc_getClass("SBWallpaperEffectView")) %init(SBWallpaperEffect);
            if (objc_getClass("SBDockView")) %init(Dock);
            if (objc_getClass("SBIconView")) %init(Widgets);
            // Control Center's UI may load later than SpringBoard's own classes.
            if (!objc_getClass("CCUIContentModuleContentContainerView"))
                dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
            gCCContainerClass = objc_getClass("CCUIContentModuleContentContainerView");
            if (gCCContainerClass) %init(ControlCenter);
            HookIcons();
        }
        %init(Effects);

        int token;
        notify_register_dispatch(kChanged, &token, dispatch_get_main_queue(), ^(int t) {
            LoadPrefs();
            RefreshAll();
        });
    }
}
