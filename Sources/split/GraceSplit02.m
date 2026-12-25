#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
typedef struct __IOSurface *IOSurfaceRef;
uint32_t IOSurfaceGetPixelFormat(IOSurfaceRef surface);
size_t IOSurfaceGetWidth(IOSurfaceRef surface);
size_t IOSurfaceGetHeight(IOSurfaceRef surface);
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef surface);
void *IOSurfaceGetBaseAddress(IOSurfaceRef surface);
int IOSurfaceLock(IOSurfaceRef surface, uint32_t options, uint32_t *seed);
int IOSurfaceUnlock(IOSurfaceRef surface, uint32_t options, uint32_t *seed);
#import <math.h>
#import <string.h>
#import <time.h>


@interface NSObject (JQSPrivate02)
- (id)createSnapshot;
- (BOOL)capture;
- (CGImageRef)CGImage;
+ (id)serviceWithDefaultShellEndpoint;
+ (id)optionsWithDictionary:(NSDictionary *)dictionary;
- (void)openApplication:(NSString *)bundleId withOptions:(id)options
             completion:(void (^)(id, NSError *))completion;
- (CGFloat)minimumTranslationForKillingContainer;
- (id)currentLayoutState;
+ (id)mainDisplaySceneManager;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (id)sceneIdentityForApplication:(id)app;
- (id)existingSceneHandleForSceneIdentity:(id)identity;
- (id)displayIdentity;
+ (id)defaultRequestForApplication:(id)app sceneIdentity:(id)identity displayIdentity:(id)display;
- (id)fetchOrCreateApplicationSceneHandleForRequest:(id)request;
- (id)sceneIfExists;
- (id)windowScene;
- (id)settings;
- (id)clientSettings;
- (NSString *)identifier;
- (void)updateSettingsWithBlock:(void (^)(id))block;
- (id)processState;
- (int)pid;
- (NSString *)displayName;
- (id)windowForSystemGestures;
- (id)_systemGestureView;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (CGFloat)defaultStatusBarHeightForOrientation:(NSInteger)orientation;
- (UIEdgeInsets)peripheryInsets;
- (CGRect)frame;
- (NSInteger)interfaceOrientation;
- (NSUInteger)supportedInterfaceOrientations;
@end





static NSString *jqsDecodeString(const uint8_t *bytes, NSUInteger length, int mul, int add) {
    char buf[128];
    for (NSUInteger i = 0; i < length; i++) {
        buf[i] = (char)(bytes[i] ^ (uint8_t)((int)i * mul + add));
    }
    buf[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buf];
    memset(buf, 0, length + 1);
    return result;
}


void jqsForegroundAppChanged(NSString *bundleId) {
    NSString *copied = bundleId.length ? [bundleId copy] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (copied == jqsFocusedBundleId || [copied isEqualToString:jqsFocusedBundleId]) {
            return;
        }
        jqsFocusedBundleId = copied;
        jqsHandleForegroundApp(copied);
    });
}

void jqsHandleForegroundApp(NSString *bundleId) {
    if (jqsSceneRecords.count) {
        jqsPruneFloatRecords(nil);
    }
    _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
    if (item.window && item.minimized && jqsItemIsLocked(item)) {
        jqsSetMinimized(bundleId, nil, nil, nil);
    }
    for (_JQS573996df *each in jqsItemsByBundle.allValues) {
        jqsSyncUnderLock(each);
    }
    jqsLayoutAllItems();
}

UIImage *jqsSnapshotFloatWindow(NSString *bundleId, CGSize size, JQSGeometry *outGeom) {
    BOOL pointSized = [[NSThread currentThread].threadDictionary[@"MCPVScreenSnapshotPointSized"] boolValue];
    __block UIImage *image = nil;
    __block IOSurfaceRef surface = NULL;
    __block id snapshot = nil;
    __block CGFloat surfaceScale = 0;
    void (^work)(void) = ^{
        _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
        id scene = item.scene;
        if (scene && [scene respondsToSelector:@selector(createSnapshot)]) {
            id snap = [scene createSnapshot];
            if (![snap respondsToSelector:@selector(capture)] || [snap capture]) {
                if ([snap respondsToSelector:@selector(CGImage)] && [snap CGImage]) {
                    image = [UIImage imageWithCGImage:(CGImageRef)[snap CGImage]
                                                scale:UIScreen.mainScreen.scale
                                          orientation:UIImageOrientationUp];
                }
                if (pointSized && [snap respondsToSelector:@selector(IOSurface)]) {
                    surface = ((IOSurfaceRef (*)(id, SEL))objc_msgSend)(snap, @selector(IOSurface));
                    if (surface) {
                        CFRetain(surface);
                        snapshot = snap;
                        surfaceScale = UIScreen.mainScreen.scale;
                    }
                }
            }
        }
    };
    if (!NSThread.isMainThread) {
        dispatch_sync(dispatch_get_main_queue(), work);
    } else {
        work();
    }
    if (surface) {
        if (surfaceScale >= 1.0 && IOSurfaceGetPixelFormat(surface) == 0x77333072) {
            size_t fullWidth = IOSurfaceGetWidth(surface);
            size_t fullHeight = IOSurfaceGetHeight(surface);
            size_t bytesPerRow = IOSurfaceGetBytesPerRow(surface);
            size_t width = (size_t)round((double)fullWidth / surfaceScale);
            size_t height = (size_t)round((double)fullHeight / surfaceScale);
            if (width && height && width <= fullWidth && height <= fullHeight) {
                if (jqsGammaTableOnce != -1) {
                    jqsBuildGammaTableOnce();
                }
                size_t rowBytes = width * 4;
                NSMutableData *data = [NSMutableData dataWithLength:height * rowBytes];
                uint8_t *dst = data.mutableBytes;
                if (IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL) == 0) {
                    uint8_t *src = IOSurfaceGetBaseAddress(surface);
                    for (size_t y = 0; y < height; y++) {
                        size_t srcY = height ? (y * fullHeight) / height : 0;
                        uint8_t *row = dst + y * rowBytes;
                        size_t step = 0;
                        for (size_t x = 0; x < width; x++) {
                            size_t srcX = width ? step / width : 0;
                            uint32_t pixel = *(uint32_t *)(src + srcY * bytesPerRow + srcX * 4);
                            row[0] = jqsGammaTable[(pixel >> 20) & 0x3ff];
                            row[1] = jqsGammaTable[(pixel >> 10) & 0x3ff];
                            row[2] = jqsGammaTable[pixel & 0x3ff];
                            row[3] = 0xff;
                            row += 4;
                            step += fullWidth;
                        }
                    }
                    IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
                    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
                    CGImageRef cgImage = CGImageCreate(width, height, 8, 32, rowBytes, colorSpace,
                                                       0x4005, provider, NULL, false, kCGRenderingIntentDefault);
                    CGDataProviderRelease(provider);
                    CGColorSpaceRelease(colorSpace);
                    if (cgImage) {
                        UIImage *converted = [UIImage imageWithCGImage:cgImage scale:1.0
                                                           orientation:UIImageOrientationUp];
                        CGImageRelease(cgImage);
                        if (converted) {
                            image = converted;
                        }
                    }
                }
            }
        }
        CFRelease(surface);
        snapshot = nil;
    }
    if (!image) {
        return nil;
    }
    NSInteger orientation = jqsOrientationForBundle(bundleId);
    CGRect screenBounds = UIScreen.mainScreen.fixedCoordinateSpace.bounds;
    CGAffineTransform transform = jqsOrientationTransform(orientation);
    CGSize imageSize = image.size;
    if ((size.width <= size.height) == (screenBounds.size.width < imageSize.width)) {
        UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
        format.scale = image.scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *source = image;
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextConcatCTM(context.CGContext, transform);
            [source drawInRect:CGRectMake(0, 0, source.size.width, source.size.height)];
        }];
    }
    if (outGeom) {
        CGFloat outWidth = size.width;
        CGFloat outHeight = size.height;
        if ((NSUInteger)(orientation - 3) > 1) {
            outWidth = size.height;
            outHeight = size.width;
        }
        outGeom->fields[0] = 0;
        outGeom->fields[1] = 0;
        outGeom->fields[2] = size.width;
        outGeom->fields[3] = size.height;
        outGeom->fields[4] = 0;
        outGeom->fields[5] = 0;
        outGeom->fields[6] = outHeight;
        outGeom->fields[7] = outWidth;
        outGeom->fields[8] = transform.a;
        outGeom->fields[9] = transform.b;
        outGeom->fields[10] = transform.c;
        outGeom->fields[11] = transform.d;
        outGeom->fields[12] = transform.tx;
        outGeom->fields[13] = transform.ty;
        outGeom->fields[14] = orientation < 2 ? 1 : orientation;
    }
    return image;
}

BOOL jqsPointInFloatWindow(NSString *bundleId, CGPoint point, CGPoint *outPoint, NSString **outError) {
    CGPoint transformed = jqsInverseTransformPoint(bundleId, point);
    __block NSString *error = @"";
    __block CGPoint result = CGPointZero;
    __block BOOL ok = NO;
    void (^work)(void) = ^{
        _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
        if (!item.window || !item.sceneView) {
            error = @"浮窗没开";
            return;
        }
        if (item.minimized) {
            item.minimized = NO;
            item.window.transform = CGAffineTransformIdentity;
            item.window.alpha = 1.0;
            jqsLayoutFloatWindow(item);
            item.window.hidden = NO;
            jqsRefreshPanelCells();
            [item.window layoutIfNeeded];
        }
        if (item.raisedAt != jqsRaiseSeq) {
            jqsRaiseItem(item);
            [CATransaction flush];
        }
        CGPoint inWindow = [item.sceneView convertPoint:transformed toView:nil];
        id space = item.window.windowScene ? item.window.windowScene.coordinateSpace
                                           : UIScreen.mainScreen.fixedCoordinateSpace;
        CGPoint converted = [item.window convertPoint:inWindow toCoordinateSpace:space];
        result = [space convertPoint:converted
                 toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
        ok = YES;
    };
    if (!NSThread.isMainThread) {
        dispatch_sync(dispatch_get_main_queue(), work);
    } else {
        work();
    }
    if (outPoint && ok) {
        *outPoint = result;
    }
    if (outError && !ok) {
        *outError = error;
    }
    return ok;
}

CGPoint jqsInverseTransformPoint(NSString *bundleId, CGPoint point) {
    NSInteger orientation = jqsOrientationForBundle(bundleId);
    CGAffineTransform transform = CGAffineTransformInvert(jqsOrientationTransform(orientation));
    return CGPointApplyAffineTransform(point, transform);
}


void jqsLayoutFloatWindow(_JQS573996df *item) {
    if (item.minimized) {
        return;
    }
    // 0.8.17：正在移交全屏的那一块已经铺满整屏了，别再被这里弹回小窗
    if (item == jqsHandOffItem) {
        return;
    }
    if (item.throwing) {
        jqsStopThrowing(item, nil);
    }
    if (item.splitRole) {
        jqsLayoutSplitItem(item);
        return;
    }
    if ([item.chrome.firstObject isHidden]) {
        for (UIView *view in item.chrome) {
            view.hidden = NO;
        }
    }
    if (item.clip.layer.mask || !item.clip.clipsToBounds || item.splitCaps) {
        item.clip.layer.mask = nil;
        CGFloat scale = item.scale == 0 ? 0.4 : item.scale;
        CGFloat radius = round(jqsDisplayCornerRadius() * scale * 10.0) / 10.0;
        item.clip.layer.cornerRadius = MAX(8.0, radius);
        item.clip.clipsToBounds = YES;
        item.clip.backgroundColor = UIColor.systemBackgroundColor;
        for (UIView *view in item.splitCaps) {
            [view removeFromSuperview];
        }
        item.splitCaps = nil;
        [item.splitMenu removeFromSuperview];
        item.splitMenu = nil;
        item.window.layer.shadowOpacity = 0.35;
    }
    JQSWindowLayout geom = jqsWindowGeom(item.window);
    CGFloat hostWidth = geom.fields[0];
    CGFloat hostHeight = geom.fields[1];
    CGAffineTransform hostTransform = CGAffineTransformMake(geom.fields[2], geom.fields[3], geom.fields[4],
                                                            geom.fields[5], geom.fields[6], geom.fields[7]);
    if (item.clip && item.sceneView && item.sceneView.superview != item.clip) {
        [item.clip insertSubview:item.sceneView atIndex:0];
    }
    CGFloat wantScale = item.wantScale;
    NSInteger orientation = item.orientation;
    CGSize screen = jqsFixedSize();
    BOOL landscape = orientation == 3 || orientation == 4;
    CGFloat contentWidth = landscape ? screen.height : screen.width;
    CGFloat contentHeight = landscape ? screen.width : screen.height;
    CGFloat fit = MIN((hostWidth - 8.0) / contentWidth, (hostHeight - 64.0) / contentHeight);
    CGFloat scale = MIN(MAX(wantScale, 0.25), MIN(fit, 0.7));
    item.scale = scale;
    scale = item.scale;
    orientation = item.orientation;
    screen = jqsFixedSize();
    landscape = orientation == 3 || orientation == 4;
    contentWidth = landscape ? screen.height : screen.width;
    contentHeight = landscape ? screen.width : screen.height;
    if (item.clip.clipsToBounds && !item.clip.layer.mask) {
        CGFloat radius = round(item.scale * jqsDisplayCornerRadius() * 10.0) / 10.0;
        item.clip.layer.cornerRadius = MAX(8.0, radius);
    }
    CGPoint spot = item.spot;
    CGFloat width = round(scale * contentWidth);
    CGFloat halfWidth = width * 0.5;
    CGFloat centerX = MAX(halfWidth + 4.0, hostWidth * spot.x);
    centerX = MIN(hostWidth - halfWidth - 4.0, centerX);
    spot = item.spot;
    CGFloat height = round(scale * contentHeight);
    CGFloat halfHeight = height * 0.5;
    CGFloat centerY = MAX(halfHeight + 30.0, hostHeight * spot.y);
    centerY = MIN(hostHeight - halfHeight - 12.0, centerY);
    item.spot = CGPointMake(centerX / hostWidth, centerY / hostHeight);
    CGSize applied = CGRectApplyAffineTransform(CGRectMake(0, 0, width, height), hostTransform).size;
    item.window.frame = CGRectInset(CGRectMake(
        round(hostTransform.tx + centerY * hostTransform.c +
              centerX * hostTransform.a - applied.width * 0.5),
        round(hostTransform.ty + centerY * hostTransform.d +
              centerX * hostTransform.b - applied.height * 0.5),
        applied.width, applied.height), -28.0, -28.0);
    if (item.lift != 0 || item.bump.x != 0 || item.bump.y != 0) {
        CGPoint bump = item.bump;
        CGFloat lift = item.lift;
        CGRect current = item.window.frame;
        CGFloat dx = hostTransform.tx + (bump.y - lift) * hostTransform.c + bump.x * hostTransform.a;
        CGFloat dy = hostTransform.ty + (bump.y - lift) * hostTransform.d + bump.x * hostTransform.b;
        item.window.frame = CGRectOffset(current, round(dx), round(dy));
    }
    item.content.transform = CGAffineTransformIdentity;
    item.content.bounds = CGRectMake(0, 0, width, height);
    item.sceneView.superview.frame = item.content.bounds;
    BOOL locked = jqsItemIsLocked(item);
    UIView *minimizeInner = item.minimizeButton.subviews.firstObject;
    if (!locked) {
        minimizeInner.backgroundColor = [UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:1.0];
        minimizeInner.alpha = 1.0;
    } else {
        minimizeInner.backgroundColor = UIColor.systemGray3Color;
        minimizeInner.alpha = 0.6;
    }
    item.minimizeButton.accessibilityTraits = locked ? UIAccessibilityTraitNotEnabled
                                                     : UIAccessibilityTraitButton;
    BOOL coverHidden = !(item.scale <= 0.251 && !locked);
    item.cover.hidden = coverHidden;
    BOOL under = jqsIsSplitBundle(item);
    jqsUpdateRing(item, CGSizeMake(width, height), (!coverHidden) | under, under);
    CGFloat strip = 10.0;
    if (item.orientation != 3 && item.orientation != 4) {
        strip = MIN(MAX(10.0, round(item.scale * 54.0)), 24.0);
    }
    item.stripHeight.constant = strip + 28.0;
    item.dotsY.constant = strip * 0.5;
    CGFloat ratio = item.scale / 0.4;
    CGFloat progress = MAX(0.0, (item.scale - 0.25) / 0.75);
    CGFloat controlsScale = MIN(MAX(ratio, 0.8), 1.3);
    item.controls.transform = CGAffineTransformMakeScale(controlsScale, controlsScale);
    if (item.dotsScale > 0 && fabs(item.scale - item.dotsScale) > 0.0005) {
        __weak _JQS573996df *weakItem = item;
        jqsFadeDotsOut(item.dots, ^BOOL {
            return jqsItemResizing(weakItem);
        });
    }
    item.dotsScale = item.scale;
    CGFloat dotSize = round(MIN(progress, 1.0) * 13.0 + 11.0);
    if (item.dotSize != dotSize) {
        item.dotSize = dotSize;
        item.dots.image = jqsDotsImage(dotSize);
    }
    CGFloat grip = MIN(MAX(10.0, round(ratio * 14.0)), 18.0);
    CGFloat gripWidth = MAX(round(width * 0.3), grip + grip);
    NSArray<NSNumber *> *sizes = @[@(gripWidth + 28.0), @(grip + 28.0 + 8.0),
                                   @(gripWidth + 28.0), @(grip + 28.0 + 8.0),
                                   @(grip + 28.0)];
    for (NSUInteger i = 0; i < item.gripSizes.count && i < sizes.count; i++) {
        [(NSLayoutConstraint *)item.gripSizes[i] setConstant:sizes[i].doubleValue];
    }
    CGFloat corner = item.clip.layer.cornerRadius > 0 ? item.clip.layer.cornerRadius : 16.0;
    if (item.arcs.count == 2) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        CGFloat arcSize = MAX(ceil(corner) + 10.0, 34.0);
        [(CALayer *)item.arcs[0] setFrame:CGRectMake(width - arcSize, height - arcSize, arcSize, arcSize)];
        [(CALayer *)item.arcs[1] setFrame:CGRectMake(0, height - arcSize, arcSize, arcSize)];
        CGFloat radius = MAX(2.0, corner - 5.0);
        for (NSUInteger i = 0; i < 2; i++) {
            CGFloat centerArcX = i == 0 ? arcSize - corner : corner;
            CGFloat start = i == 0 ? 0.1 : 1.6707963267948966;
            CGFloat end = i == 0 ? 1.4707963267948965 : 3.041592653589793;
            UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(centerArcX, arcSize - corner)
                                                                radius:radius
                                                            startAngle:start
                                                              endAngle:end
                                                             clockwise:YES];
            [(CAShapeLayer *)item.arcs[i] setPath:path.CGPath];
        }
        [CATransaction commit];
    }
    item.content.center = CGPointMake(width * 0.5 + 28.0, height * 0.5 + 28.0);
    item.content.transform = jqsLookTransform(width, height, item, hostTransform);
    item.sceneView.transform = CGAffineTransformIdentity;
    orientation = item.orientation;
    screen = jqsFixedSize();
    landscape = orientation == 3 || orientation == 4;
    contentWidth = landscape ? screen.height : screen.width;
    contentHeight = landscape ? screen.width : screen.height;
    item.sceneView.bounds = CGRectMake(0, 0, contentWidth, contentHeight);
    item.sceneView.center = CGPointMake(halfWidth, halfHeight);
    item.sceneView.transform = CGAffineTransformMakeScale(item.scale, item.scale);
    [item.content layoutIfNeeded];
}

void jqsRefreshPanelCells(void) {
    NSArray *items = jqsMinimizedItems();
    if (items.count == 0 && !jqsPanel.window) {
        return;
    }
    _JQS554d6b94 *panel = jqsSidebar();
    NSMutableArray *cells = [NSMutableArray array];
    for (_JQS573996df *item in items) {
        _JQSa28eeb66 *cell = nil;
        for (_JQSa28eeb66 *existing in panel.cells) {
            if (existing.item == item) {
                cell = existing;
            }
        }
        if (!cell) {
            cell = [_JQSa28eeb66 new];
            cell.item = item;
            cell.layer.shadowColor = UIColor.blackColor.CGColor;
            cell.layer.shadowOpacity = 0.3;
            cell.layer.shadowRadius = 7.0;
            cell.layer.shadowOffset = CGSizeMake(0, 3.0);
            UIView *clip = [UIView new];
            clip.backgroundColor = UIColor.systemBackgroundColor;
            clip.layer.cornerRadius = 16.0;
            clip.layer.cornerCurve = kCACornerCurveContinuous;
            clip.clipsToBounds = YES;
            clip.userInteractionEnabled = NO;
            [cell addSubview:clip];
            cell.clip = clip;
            UIView *shield = [UIView new];
            shield.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
            shield.layer.cornerRadius = 16.0;
            shield.layer.cornerCurve = kCACornerCurveContinuous;
            [cell addSubview:shield];
            cell.shield = shield;
            NSArray *colors = jqsIconColors(item.iconImage);
            CALayer *ring = [CALayer layer];
            ring.opacity = 0.8;
            CAGradientLayer *gradient = [CAGradientLayer layer];
            gradient.type = kCAGradientLayerConic;
            gradient.startPoint = CGPointMake(0.5, 0.5);
            gradient.endPoint = CGPointMake(1.0, 0.5);
            gradient.colors = @[(id)[colors[0] colorWithAlphaComponent:0.2].CGColor,
                                (id)[colors[1] CGColor],
                                (id)[colors[0] CGColor],
                                (id)[colors[0] colorWithAlphaComponent:0.2].CGColor];
            gradient.locations = @[@0, @0.45, @0.75, @1];
            [ring addSublayer:gradient];
            CAShapeLayer *mask = [CAShapeLayer layer];
            mask.fillColor = NULL;
            mask.strokeColor = UIColor.blackColor.CGColor;
            mask.lineWidth = 3.0;
            ring.mask = mask;
            [clip.layer addSublayer:ring];
            cell.ring = ring;
            cell.ringMask = mask;
            cell.ringGradient = gradient;
            UIImageView *dots = [[UIImageView alloc] initWithImage:jqsDotsImage(11.0)];
            dots.tintColor = UIColor.systemGrayColor;
            dots.userInteractionEnabled = NO;
            [cell addSubview:dots];
            cell.dots = dots;
            UIImageView *badge = [[UIImageView alloc] initWithImage:item.iconImage];
            badge.layer.cornerRadius = 6.0;
            badge.layer.cornerCurve = kCACornerCurveContinuous;
            badge.clipsToBounds = YES;
            badge.layer.borderWidth = 0.5;
            badge.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.6].CGColor;
            badge.userInteractionEnabled = NO;
            [cell addSubview:badge];
            cell.badge = badge;
            NSString *bundleId = item.bundleId;
            _JQS61912705 *closeTarget = [_JQS61912705 new];
            closeTarget.block = ^{
                jqsCloseScreen(bundleId);
            };
            _JQS61912705 *focusTarget = [_JQS61912705 new];
            focusTarget.block = ^{
                jqsCloseScreenAndCollapse(bundleId);
            };
            UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[
                jqsControlButton([UIColor colorWithRed:1.0 green:0.37 blue:0.34 alpha:1.0], @"xmark", closeTarget),
                jqsControlButton([UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1.0], @"viewfinder", focusTarget),
            ]];
            controls.spacing = 4.0;
            controls.distribution = UIStackViewDistributionFillEqually;
            controls.frame = CGRectMake(0, 0, 74.0, 22.0);
            controls.hidden = YES;
            controls.alpha = 0;
            [cell addSubview:controls];
            cell.controls = controls;
            __weak _JQSa28eeb66 *weakCell = cell;
            cell.tap = [_JQS61912705 new];
            cell.tap.block = (void (^)(void))^(UIPanGestureRecognizer *gesture) {
                jqsCellTap(weakCell, bundleId, gesture);
            };
            __block CGPoint dragGrab = CGPointZero;
            __block double dragStartScale = 0;
            __block CGPoint dragStartSpot = CGPointZero;
            cell.drag = [_JQS61912705 new];
            cell.drag.block = (void (^)(void))^(UIPanGestureRecognizer *gesture) {
                jqsCellPan(weakCell, &dragGrab, &dragStartScale, &dragStartSpot, gesture);
            };
            UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:cell.drag
                                                                                   action:@selector(fire:)];
            drag.delegate = panel;
            [cell addGestureRecognizer:drag];
            [panel.scroll.panGestureRecognizer requireGestureRecognizerToFail:drag];
            cell.dragGesture = drag;
            cell.targets = @[closeTarget, focusTarget];
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:cell.tap
                                                                                  action:@selector(fire:)];
            [cell addGestureRecognizer:tap];
            NSString *name = [item.app displayName];
            cell.accessibilityLabel = name ?: bundleId;
            cell.isAccessibilityElement = YES;
            cell.accessibilityTraits = UIAccessibilityTraitButton;
        }
        if (cell.superview != panel.scroll) {
            [panel.scroll addSubview:cell];
        }
        [cells addObject:cell];
    }
    BOOL faded = NO;
    for (_JQSa28eeb66 *cell in panel.cells) {
        if (![cells containsObject:cell]) {
            if (!faded) {
                faded = cell.alpha < 0.01;
            }
            [cell removeFromSuperview];
        }
    }
    if (faded && !panel.closing) {
        panel.panel.alpha = 1.0;
    }
    panel.cells = cells;
    jqsLayoutSidebar(YES);
}

NSString *jqsShellServiceClassName(void) {
    static const uint8_t bytes[] = {0x47, 0xf6, 0x34, 0x55, 0xbd, 0xe5, 0x5d, 0xa7, 0xe9, 0x3c, 0x93, 0xdb, 0x06, 0x79, 0xbf, 0x17, 0x5e, 0x8a, 0xc4, 0x2f, 0x8f, 0xc6, 0x0a, 0x75, 0xac};
    return jqsDecodeString(bytes, 25, -0x4d, 1);
}

NSString *jqsShellOptionsClassName(void) {
    static const uint8_t bytes[] = {0x5e, 0x69, 0x6d, 0x1e, 0x14, 0x12, 0xe4, 0xdc, 0xc0, 0xb3, 0xba, 0x80, 0x9f, 0x6e, 0x56, 0x5c, 0x27, 0x35, 0x21, 0xf1, 0xe0, 0xce, 0xd5, 0xa3, 0x93};
    return jqsDecodeString(bytes, 25, 0x13, 0x18);
}

BOOL jqsOpenURLInBackground(NSString *bundleId, NSString *urlString, NSString **outError) {
    NSURL *url = urlString.length ? [NSURL URLWithString:urlString] : nil;
    if (!url) {
        if (outError) {
            *outError = [NSString stringWithFormat:@"链接无效：%@", urlString];
        }
        return NO;
    }
    Class serviceClass = NSClassFromString(jqsShellServiceClassName());
    id service = [serviceClass respondsToSelector:@selector(serviceWithDefaultShellEndpoint)]
        ? [serviceClass serviceWithDefaultShellEndpoint] : [serviceClass new];
    Class optionsClass = NSClassFromString(jqsShellOptionsClassName());
    id options = [optionsClass optionsWithDictionary:@{
        @"__PayloadURL": url,
        @"__ActivateSuspended": @YES,
        @"__PayloadOptions": @{},
    }];
    if (![service respondsToSelector:@selector(openApplication:withOptions:completion:)] || !options) {
        if (outError) {
            *outError = @"当前系统版本暂不支持";
        }
        return NO;
    }
    __block NSError *error = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [service openApplication:bundleId withOptions:options completion:^(id result, NSError *err) {
        error = err;
        dispatch_semaphore_signal(semaphore);
    }];
    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 5000000000)) == 0) {
        if (error) {
            if (outError) {
                *outError = [NSString stringWithFormat:@"后台打开链接失败：%@", error.localizedDescription];
            }
            return NO;
        }
        return YES;
    }
    if (outError) {
        *outError = @"后台打开链接超时";
    }
    return NO;
}

void jqsRequestPanelRefresh(NSString *bundleId) {
    NSString *copied = [bundleId copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (jqsSceneRecords.count == 0) {
            return;
        }
        jqsPruneFloatRecords(copied);
    });
}

void jqsPruneFloatRecords(NSString *bundleId) {
    for (NSString *key in jqsSceneRecords.allKeys) {
        NSDictionary *record = jqsSceneRecords[key];
        _JQS573996df *item = jqsItemsByBundle[key];
        if (!item || jqsIsSplitBundle(item)) {
            [jqsSceneRecords removeObjectForKey:key];
            continue;
        }
        NSString *from = record[@"from"];
        _JQS573996df *fromItem = jqsItemsByBundle[from];
        BOOL fromLocked = fromItem ? jqsIsSplitBundle(fromItem) : NO;
        BOOL matches = bundleId ? [from isEqualToString:bundleId] : NO;
        NSDate *at = record[@"at"];
        BOOL keep = fromLocked;
        if (at.timeIntervalSinceNow > -5.0 || !matches) {
            keep = fromLocked;
        } else {
            keep = NO;
        }
        if (!keep) {
            [jqsSceneRecords removeObjectForKey:key];
            jqsCloseItemForBundle(key);
        }
    }
}

@implementation _JQSe97d8538 (GraceSplit02)

- (UIGestureRecognizerState)state {
    return UIGestureRecognizerStateEnded;
}

- (UIView *)view {
    return self.fakeView;
}

- (NSUInteger)numberOfTouches {
    return 1;
}

- (CGPoint)locationInView:(UIView *)view {
    UIView *fake = self.fakeView;
    CGPoint point = CGPointMake(CGRectGetMidX(fake.bounds), 24.0);
    if (view && fake != view) {
        point = [fake convertPoint:point toView:view];
    }
    return point;
}

- (CGPoint)locationOfTouch:(NSUInteger)touchIndex inView:(UIView *)view {
    return [self locationInView:view];
}

@end

@implementation _JQS4ebd6f28 (GraceSplit02)

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}

@end


NSString *jqsSwitcherContainerClassName(void) {
    static const uint8_t bytes[] = {0x22, 0xa2, 0x09, 0xd2, 0x58, 0xf5, 0x6f, 0x29, 0x9e, 0x31, 0xb3, 0x55, 0xcd, 0x71, 0xf1, 0xbb, 0x15, 0xb5, 0x52, 0xed, 0x72, 0xe2, 0x8f, 0x0b, 0xb0, 0x26, 0xd2, 0x54};
    return jqsDecodeString(bytes, 28, 'o', 0x71);
}

NSString *jqsSwitcherControllerClassName(void) {
    static const uint8_t bytes[] = {0x84, 0xac, 0x43, 0x70, 0x46, 0x23, 0x05, 0x2b, 0xf8, 0xcf, 0xc9, 0xb7, 0x83, 0x67, 0x6b, 0x66, 0x2e, 0x3b, 0x02, 0xcf, 0xcc, 0xd4, 0xa5, 0x9a, 0x90, 0x7a, 0x41, 0x21, 0x29};
    return jqsDecodeString(bytes, 29, 0x17, -0x29);
}

static void jqsScrollWillEndDragging(id self, SEL _cmd, UIScrollView *scrollView,
                                    CGPoint velocity, CGPoint *targetContentOffset) {
    ((void (*)(id, SEL, UIScrollView *, CGPoint, CGPoint *))jqsOrigScrollWillEndDragging)(
        self, _cmd, scrollView, velocity, targetContentOffset);
    if (!jqsPrefEnabled || !jqsPrefCardPull) {
        return;
    }
    CGPoint translation = [scrollView.panGestureRecognizer translationInView:self];
    id pageView = jqsValueForKeySafe(self, @"_pageView");
    UIView *view = self;
    if ([pageView isKindOfClass:UIView.class] && [pageView bounds].size.height > 0) {
        view = pageView;
    }
    CGFloat height = view.bounds.size.height;
    CGFloat minimum = 0;
    if ([self respondsToSelector:@selector(minimumTranslationForKillingContainer)]) {
        minimum = [(id)self minimumTranslationForKillingContainer];
    }
    CGFloat threshold = MAX(minimum, height * 0.4);
    if (translation.y >= threshold) {
        if (fabs(translation.x) > translation.y) {
            return;
        }
    } else {
        CGFloat small = MAX(minimum * 0.5, height * 0.15);
        if (!(translation.y >= small && velocity.y <= -1.0 &&
              fabs(translation.x) <= translation.y)) {
            return;
        }
    }
    NSString *arg = jqsSingleAppBundleId(self);
    if (arg) {
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsDismissTapBlock(self, arg);
        });
    }
}

static void jqsSwitcherLayoutSubviews(id self, SEL _cmd) {
    if (!jqsOrigSwitcherLayoutSubviews) {
        Class cls = NSClassFromString(jqsSwitcherContainerClassName());
        struct objc_super superInfo = {self, class_getSuperclass(cls)};
        ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&superInfo, _cmd);
    } else {
        ((void (*)(id, SEL))jqsOrigSwitcherLayoutSubviews)(self, _cmd);
    }
    @try {
        jqsUpdateCardMenu(self);
    } @catch (NSException *exception) {
    }
}

static BOOL jqsSwitcherShouldBegin(id self, SEL _cmd, UIGestureRecognizer *recognizer) {
    if ([recognizer isKindOfClass:UITapGestureRecognizer.class]) {
        id object = objc_getAssociatedObject(self, &jqsCardMenuKey);
        CGPoint point = [recognizer locationInView:object];
        NSInteger arg = jqsCardMenuHitIndex(object, point);
        if (arg > -1) {
            dispatch_async(dispatch_get_main_queue(), ^{
                jqsCardMenuFireBlock(object, arg);
            });
            return NO;
        }
    }
    return ((BOOL (*)(id, SEL, UIGestureRecognizer *))jqsOrigSwitcherShouldBegin)(self, _cmd, recognizer);
}

static void jqsSwitcherHandleTap(id self, SEL _cmd, UIGestureRecognizer *recognizer) {
    id object = objc_getAssociatedObject(self, &jqsCardMenuKey);
    if ([recognizer isKindOfClass:UIGestureRecognizer.class]) {
        CGPoint point = [recognizer locationInView:object];
        NSInteger arg = jqsCardMenuHitIndex(object, point);
        if (arg > -1) {
            jqsCardMenuFire(object, arg);
            return;
        }
    }
    ((void (*)(id, SEL, UIGestureRecognizer *))jqsOrigSwitcherHandleTap)(self, _cmd, recognizer);
}

static void jqsSwitcherLayoutVisible(id self, SEL _cmd, id completion) {
    ((void (*)(id, SEL, id))jqsOrigSwitcherLayoutVisible)(self, _cmd, completion);
    jqsUpdateCardMenus(self, nil);
    long seq = ++jqsCardMenuSeq;
    __weak id weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000), dispatch_get_main_queue(), ^{
        jqsCardMenusRetry(weakSelf, seq);
    });
}

typedef struct {
    NSInteger field0;
    CGPoint point1;
    CGPoint point2;
} JQSScrollContext;

static void jqsSwitcherDidScroll(id self, SEL _cmd, id arg, JQSScrollContext *context) {
    jqsInstallScrollViewHook(arg);
    JQSScrollContext copy = *context;
    ((void (*)(id, SEL, id, JQSScrollContext *))jqsOrigSwitcherDidScroll)(self, _cmd, arg, &copy);
    jqsSwitcherController = self;
    jqsUpdateCardMenuAlphas();
}

void jqsInstallSwitcherHooks(void) {
    if (jqsSwitcherHooksReady) {
        return;
    }
    jqsSwitcherHooksReady = YES;
    Class layerClass = NSClassFromString(jqsSwitcherLayerClassName());
    if (layerClass) {
        jqsHookMethod(layerClass, @selector(setPosition:), (IMP)jqsSetPositionHook, &jqsOrigLayerSetPosition);
        jqsHookMethod(layerClass, @selector(setAnchorPoint:), (IMP)jqsSetAnchorPointHook, &jqsOrigLayerSetAnchorPoint);
    }
    Class container = NSClassFromString(jqsSwitcherContainerClassName());
    Method method = class_getInstanceMethod(container,
        @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:));
    if (!method) {
        return;
    }
    jqsOrigScrollWillEndDragging = method_setImplementation(method, (IMP)jqsScrollWillEndDragging);
    container = NSClassFromString(jqsSwitcherContainerClassName());
    Method layout = class_getInstanceMethod(container, @selector(layoutSubviews));
    Method superLayout = class_getInstanceMethod(class_getSuperclass(container), @selector(layoutSubviews));
    if (layout == superLayout) {
        class_addMethod(container, @selector(layoutSubviews), (IMP)jqsSwitcherLayoutSubviews,
                        method_getTypeEncoding(layout));
    } else {
        jqsOrigSwitcherLayoutSubviews = method_setImplementation(layout, (IMP)jqsSwitcherLayoutSubviews);
    }
    Method shouldBegin = class_getInstanceMethod(container, @selector(gestureRecognizerShouldBegin:));
    if (shouldBegin) {
        Method superShouldBegin = class_getInstanceMethod(class_getSuperclass(container),
                                                          @selector(gestureRecognizerShouldBegin:));
        if (shouldBegin != superShouldBegin) {
            jqsOrigSwitcherShouldBegin = method_setImplementation(shouldBegin, (IMP)jqsSwitcherShouldBegin);
        }
    }
    static const uint8_t tapBytes[] = {0x02, 0xda, 0x66, 0x32, 0xd5, 0x6a, 0x3e, 0xe0, 0x64, 0x3d, 0xca, 0x52, 0x30, 0xcb, 0x74, 0x0c, 0xcc, 0x72, 0x6d};
    SEL tapSel = NSSelectorFromString(jqsDecodeString(tapBytes, 19, 'U', 0x5d));
    Method tap = class_getInstanceMethod(container, tapSel);
    if (tap) {
        jqsOrigSwitcherHandleTap = method_setImplementation(tap, (IMP)jqsSwitcherHandleTap);
    }
    Class controller = NSClassFromString(jqsSwitcherControllerClassName());
    static const uint8_t layoutBytes[] = {0x13, 0x03, 0xf3, 0xcc, 0xb7, 0x8e, 0x6a, 0x17, 0x0d, 0xf4, 0xc3, 0xaf, 0x9c, 0x76, 0x7f, 0x2d, 0x19, 0xf2, 0xb1, 0xb2, 0x61, 0x5f, 0x26, 0x32, 0xfb, 0xda, 0xaa, 0x91, 0x45, 0x37, 0x0f, 0xe6, 0xc2, 0xf5};
    SEL layoutSel = NSSelectorFromString(jqsDecodeString(layoutBytes, 34, '#', 0x4c));
    Method layoutVisible = class_getInstanceMethod(controller, layoutSel);
    if (layoutVisible) {
        jqsOrigSwitcherLayoutVisible = method_setImplementation(layoutVisible, (IMP)jqsSwitcherLayoutVisible);
    }
    controller = NSClassFromString(jqsSwitcherControllerClassName());
    char scrollName[33] = "scrollViewDidScroll:withContext:";
    SEL scrollSel = NSSelectorFromString([NSString stringWithUTF8String:scrollName]);
    memset(scrollName, 0, sizeof(scrollName));
    Method didScroll = class_getInstanceMethod(controller, scrollSel);
    if (didScroll && strcmp(method_getTypeEncoding(didScroll),
                            "v64@0:8@16{?=q{CGPoint=dd}{CGPoint=dd}}24") == 0) {
        jqsOrigSwitcherDidScroll = method_setImplementation(didScroll, (IMP)jqsSwitcherDidScroll);
    }
}

JQSWindowLayout jqsWindowGeom(UIWindow *window) {
    JQSGeometry geometry = jqsCurrentGeometry();
    double info[15] = {0};
    for (NSInteger i = 0; i < 14; i++) info[i] = geometry.fields[i];
    info[14] = geometry.orientation;
    id fixed = UIScreen.mainScreen.fixedCoordinateSpace;
    id space = window.windowScene ? window.windowScene.coordinateSpace : fixed;
    CGPoint origin = [space convertPoint:CGPointZero fromCoordinateSpace:fixed];
    CGPoint xPoint = [space convertPoint:CGPointMake(1.0, 0) fromCoordinateSpace:fixed];
    CGPoint yPoint = [space convertPoint:CGPointMake(0, 1.0) fromCoordinateSpace:fixed];
    JQSWindowLayout geom;
    geom.orientation = info[14];
    geom.fields[0] = info[6];
    geom.fields[1] = info[7];
    CGAffineTransform base = CGAffineTransformMake(info[8], info[9], info[10], info[11], info[12], info[13]);
    CGAffineTransform axes = CGAffineTransformMake(xPoint.x - origin.x, xPoint.y - origin.y,
                                                   yPoint.x - origin.x, yPoint.y - origin.y,
                                                   origin.x, origin.y);
    CGAffineTransform combined = CGAffineTransformConcat(base, axes);
    geom.fields[2] = combined.a;
    geom.fields[3] = combined.b;
    geom.fields[4] = combined.c;
    geom.fields[5] = combined.d;
    geom.fields[6] = combined.tx;
    geom.fields[7] = combined.ty;
    geom.fields[8] = round(combined.a);
    geom.fields[9] = round(combined.b);
    geom.fields[10] = round(combined.c);
    geom.fields[11] = round(combined.d);
    geom.fields[12] = 0;
    geom.fields[13] = 0;
    return geom;
}

void jqsRestoreFloatWindow(NSString *bundleId, BOOL arg) {
    jqsSetMinimized(bundleId, arg, nil, nil);
}

BOOL jqsAppIsForeground(NSString *bundleId) {
    id manager = jqsSceneManager();
    id state = [manager currentLayoutState];
    return jqsStringContainsWord(state, bundleId);
}

id jqsSceneManager(void) {
    static const uint8_t bytes[] = {0x5a, 0xb4, 0xb0, 0xb3, 0xd8, 0xc4, 0xf2, 0xc9, 0x10, 0x30, 0x2a, 0x5f, 0x40, 0x60, 0xbc, 0x83, 0xb6, 0xb4, 0xd7, 0xc9, 0xe3, 0x1b, 0x13, 0x3b, 0x33};
    Class cls = NSClassFromString(jqsDecodeString(bytes, 25, -0x13, 9));
    return [cls mainDisplaySceneManager];
}

NSString *jqsApplicationControllerClassName(void) {
    static const uint8_t bytes[] = {0xc6, 0xd8, 0xde, 0xd4, 0xd9, 0xc2, 0xda, 0xdb, 0xdc, 0xb6, 0xae, 0xa3, 0xbf, 0x95, 0xb4, 0x8e, 0x91, 0x98, 0x80, 0x98, 0x95, 0x9b, 0x71};
    return jqsDecodeString(bytes, 23, 5, 0x95);
}

NSString *jqsSceneHandleRequestClassName(void) {
    static const uint8_t bytes[] = {0xbf, 0x1b, 0x87, 0x43, 0xd0, 0x61, 0x13, 0x84, 0x35, 0xb5, 0x47, 0xf4, 0x66, 0x26, 0x81, 0x2a, 0xd2, 0x4c, 0xde, 0x62, 0x1e, 0xb9, 0x26, 0xd2, 0x76, 0xf4, 0x8f, 0x1e, 0xbd, 0x36, 0xc6};
    return jqsDecodeString(bytes, 31, 'm', -0x14);
}

void jqsOpenFloatWindow(CGPoint spot, NSString *bundleId, void (^done)(NSString *error)) {
    void (^finish)(NSString *) = ^(NSString *error) {
        if (done) {
            done(error);
        }
    };
    if (!bundleId.length) {
        finish(@"找不到这个 App");
        return;
    }
    if (!jqsItemsByBundle) {
        jqsItemsByBundle = [NSMutableDictionary dictionary];
    }
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    if (item) {
        if (item.window) {
            JQSWindowLayout geom = jqsWindowGeom(item.window);
            item.spot = CGPointMake(spot.x / geom.fields[0], spot.y / geom.fields[1]);
            if (!item.minimized) {
                jqsLayoutFloatWindow(item);
            } else {
                jqsSetMinimized(bundleId, nil, nil, nil);
            }
            jqsRaiseItem(item);
        }
        finish(nil);
        return;
    }
    if (!jqsSceneHooksInstalled) {
        static const uint8_t selBytes[] = {0x6a, 0xb1, 0x2c, 0xb9, 0x07, 0x93, 0xb9, 0x79, 0xf3, 0x5e, 0xd2, 0x36, 0xb2, 0x3b, 0x9b, 0x0c, 0x50, 0xe2, 0x7b, 0xcd, 0x4d, 0xa3, 0x04, 0x89, 0x19, 0x92, 0xc9, 0x71, 0xd6, 0x7d, 0xde, 0x3c, 0xa1, 0x0b, 0x81, 0x1b, 0x7a, 0xac};
        SEL sel = NSSelectorFromString(jqsDecodeString(selBytes, 38, -0x73, 0x35));
        static const uint8_t clsBytes[] = {0x80, 0x9c, 0xa4, 0x95, 0x96, 0x64, 0x51, 0x49, 0x58, 0x46, 0x2d, 0x2d, 0x2e, 0x31, 0x0e, 0x1d, 0xed, 0xeb, 0xd4, 0xc5, 0xc1, 0xdb, 0xa2, 0xb5, 0xa9};
        Class cls = NSClassFromString(jqsDecodeString(clsBytes, 25, 0x0b, -0x2d));
        Method method = class_getInstanceMethod(cls, sel);
        if (!method) {
            finish(@"当前系统版本暂不支持");
            return;
        }
        jqsOrigSceneSettingsUpdate = method_setImplementation(method, (IMP)jqsSceneInterceptUpdate);
        if (!jqsServiceHooksInstalled) {
            jqsServiceHooksInstalled = YES;
            static const uint8_t sel2Bytes[] = {0x8b, 0x74, 0x51, 0x43, 0x29, 0x0c, 0x25, 0xee, 0xd2, 0xc3, 0xa3, 0xbc, 0x91, 0x33, 0x76, 0x52, 0x26, 0x39, 0x1e, 0xe2, 0xd3, 0xc1, 0xa3, 0xb5, 0xb1, 0x75, 0x6a, 0x43, 0x2d, 0x3a, 0x0f, 0xf7, 0xf1, 0xc2, 0xac, 0x85, 0x89, 0x70, 0x63, 0x4e, 0x33, 0x21, 0x50, 0x08, 0xfd, 0xdd, 0xd6, 0x90, 0x87, 0x90, 0x62, 0x4b, 0x59, 0x25, 0x0f, 0x14, 0xfe, 0x9f};
            SEL sel2 = NSSelectorFromString(jqsDecodeString(sel2Bytes, 58, 0x15, -8));
            Class cls2 = NSClassFromString(jqsSBMainWorkspaceName());
            Method method2 = class_getInstanceMethod(cls2, sel2);
            if (method2) {
                jqsOrigSystemServiceHandleOpen = method_setImplementation(method2, (IMP)jqsSystemServiceHandleOpen);
            }
        }
        jqsSceneOrientations = [NSMutableDictionary dictionary];
        jqsTouchBundles = [NSMutableSet set];
        jqsTouchPids = [NSMutableDictionary dictionary];
        jqsTouchOrientations = [NSMutableDictionary dictionary];
        jqsSceneHooksInstalled = YES;
    }
    if (jqsAppIsForeground(bundleId) && !jqsSplitLaunchActive) {
        finish(@"这个 App 正开在主屏上，先切到别的 App 再拖出来");
        return;
    }
    id manager = jqsSceneManager();
    Class controllerClass = NSClassFromString(jqsApplicationControllerClassName());
    id app = [[controllerClass sharedInstance] applicationWithBundleIdentifier:bundleId];
    if (!app) {
        finish(@"找不到这个 App");
        return;
    }
    id identity = [manager sceneIdentityForApplication:app];
    id handle = [manager existingSceneHandleForSceneIdentity:identity];
    if (!handle) {
        Class requestClass = NSClassFromString(jqsSceneHandleRequestClassName());
        id request = [requestClass defaultRequestForApplication:app
                                                  sceneIdentity:identity
                                                displayIdentity:[manager displayIdentity]];
        handle = [manager fetchOrCreateApplicationSceneHandleForRequest:request];
        if (!handle) {
            finish(@"这个 App 暂时打不开，请稍后再试");
            return;
        }
    }
    if (![handle respondsToSelector:@selector(newSceneViewWithReferenceSize:contentOrientation:containerOrientation:hostRequester:)] &&
        ![handle respondsToSelector:@selector(newSceneViewWithReferenceSize:orientation:hostRequester:)]) {
        finish(@"这个系统版本暂不支持浮窗");
        return;
    }
    item = [_JQS573996df new];
    item.bundleId = bundleId;
    item.app = app;
    item.handle = handle;
    jqsItemsByBundle[bundleId] = item;
    jqsLaunchFloatItem(item, ^(NSString *error) {
        jqsFinishOpenFloatWindow(bundleId, item, finish, spot, error);
    });
}

void jqsLaunchFloatItem(_JQS573996df *item, void (^done)(NSString *error)) {
    if ([item.handle sceneIfExists]) {
        jqsWaitForScene(item, 0, done);
        return;
    }
    Class serviceClass = NSClassFromString(jqsShellServiceClassName());
    id service = [serviceClass respondsToSelector:@selector(serviceWithDefaultShellEndpoint)]
        ? [serviceClass serviceWithDefaultShellEndpoint] : [serviceClass new];
    Class optionsClass = NSClassFromString(jqsShellOptionsClassName());
    id options = [optionsClass optionsWithDictionary:@{@"__ActivateSuspended": @YES}];
    if (![service respondsToSelector:@selector(openApplication:withOptions:completion:)] || !options) {
        done(@"当前系统版本暂不支持");
        return;
    }
    __weak _JQS573996df *weakItem = item;
    [service openApplication:item.bundleId withOptions:options completion:^(id result, NSError *error) {
        jqsRecordLaunchError(weakItem, result, error);
    }];
    jqsWaitForScene(item, 0x30, done);
}


void jqsFinishOpenFloatWindow(NSString *bundleId, _JQS573996df *item,
                             void (^done)(NSString *), CGPoint spot, NSString *error) {
    if (error || jqsItemsByBundle[bundleId] != item) {
        if (jqsItemsByBundle[bundleId] == item) {
            [jqsItemsByBundle removeObjectForKey:bundleId];
        }
        done(error ?: @"打开过程中被关掉了");
        return;
    }
    int pid = [[item.app processState] pid];
    jqsRecordFloatPid(bundleId, pid);
    id settings = [item.scene settings];
    UIEdgeInsets safeInsets = UIEdgeInsetsZero;
    CGFloat statusBarHeight = 0;
    UIEdgeInsets periphery = UIEdgeInsetsZero;
    BOOL hasInsets = jqsScreenInsets(&safeInsets, &statusBarHeight, &periphery);
    BOOL frameMismatch = NO;
    BOOL safeMismatch = NO;
    BOOL statusMismatch = NO;
    BOOL peripheryMismatch = NO;
    if ([settings respondsToSelector:@selector(frame)]) {
        CGRect frame = [settings frame];
        CGSize screen = jqsFixedSize();
        frameMismatch = frame.size.width != screen.width || frame.size.height != screen.height;
    }
    if (hasInsets) {
        if ([settings respondsToSelector:@selector(safeAreaInsetsPortrait)]) {
            UIEdgeInsets insets = [settings safeAreaInsetsPortrait];
            safeMismatch = !UIEdgeInsetsEqualToEdgeInsets(insets, safeInsets);
        }
        if ([settings respondsToSelector:@selector(defaultStatusBarHeightForOrientation:)]) {
            statusMismatch = [settings defaultStatusBarHeightForOrientation:1] != statusBarHeight;
        }
        if ([settings respondsToSelector:@selector(peripheryInsets)]) {
            UIEdgeInsets insets = [settings peripheryInsets];
            peripheryMismatch = !UIEdgeInsetsEqualToEdgeInsets(insets, periphery);
        }
    }
    if (frameMismatch || safeMismatch || statusMismatch || peripheryMismatch) {
        jqsUpdateSceneSettings(item);
    }
    jqsSyncUnderLock(item);
    dispatch_async(dispatch_get_global_queue(0x11, 0), ^{
        jqsPingTouchBridge(bundleId, nil);
    });
    id sceneSettings = [item.scene settings];
    item.orientation = [sceneSettings respondsToSelector:@selector(interfaceOrientation)]
        ? [sceneSettings interfaceOrientation] : 1;
    id clientSettings = [item.scene clientSettings];
    item.askedSeen = [clientSettings respondsToSelector:@selector(interfaceOrientation)]
        ? [clientSettings interfaceOrientation] : 0;
    item.hostSeen = 0;
    JQSGeometry geometry = jqsCurrentGeometry();
    double info[15] = {0};
    for (NSInteger i = 0; i < 14; i++) info[i] = geometry.fields[i];
    info[14] = geometry.orientation;
    item.orientation = jqsPickOrientation(item, (NSInteger)info[14]);
    jqsApplyOrientation(item);
    jqsBuildFloatWindow(spot, item);
    if ([jqsSplitLaunching containsObject:bundleId]) {
        [jqsSplitLaunching removeObject:bundleId];
        [item.window.layer removeAllAnimations];
        item.window.transform = CGAffineTransformIdentity;
        item.window.alpha = 0;
        item.window.hidden = YES;
    }
    if (!jqsReapTimer) {
        jqsReapTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
            jqsReapDeadItems();
        }];
    }
    if (!jqsSplitTickTimer) {
        jqsSplitTickTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
            jqsSplitTick();
        }];
        jqsSplitTickTimer.tolerance = 0.01;
        [[NSRunLoop mainRunLoop] addTimer:jqsSplitTickTimer forMode:NSRunLoopCommonModes];
    }
    done(nil);
}

void jqsRecordFloatPid(NSString *bundleId, int pid) {
    @synchronized (jqsTouchBundles) {
        int oldPid = [jqsTouchPids[bundleId] intValue];
        if (oldPid > 0 && oldPid != pid) {
            NSNumber *key = @(oldPid);
            id token = jqsTouchAckTokens[key];
            if (token) {
                extern int notify_cancel(int);
                notify_cancel([token intValue]);
            }
            [jqsTouchAckTokens removeObjectForKey:key];
            [jqsPingState removeObjectForKey:key];
            [jqsPingTimes removeObjectForKey:key];
            [jqsTouchAckState removeObjectForKey:key];
            [jqsTouchLastKick removeObjectForKey:key];
            [jqsTouchLastAck removeObjectForKey:key];
        }
        if (pid < 1) {
            [jqsTouchBundles removeObject:bundleId];
            [jqsTouchPids removeObjectForKey:bundleId];
            [jqsTouchOrientations removeObjectForKey:bundleId];
        } else {
            [jqsTouchBundles addObject:bundleId];
            jqsTouchPids[bundleId] = @(pid);
        }
    }
}

void jqsSyncUnderLock(_JQS573996df *item) {
    if (!item.scene) {
        return;
    }
    BOOL locked = jqsIsSplitBundle(item);
    if (!locked) {
        if (item.underLock) {
            if ([item.underLock respondsToSelector:@selector(invalidate)]) {
                [item.underLock invalidate];
            }
            item.underLock = nil;
        }
        return;
    }
    if (item.underLock) {
        return;
    }
    static const uint8_t bytes[] = {0x9d, 0xe4, 0x63, 0xe8, 0x41, 0xc1, 0x5b, 0x80, 0x33, 0xb1, 0x05, 0x87, 0xe5, 0x58, 0xe3, 0x52, 0xdc, 0x52, 0xac, 0x29, 0xbd, 0x07, 0xbb, 0x17, 0x60, 0xea, 0x68, 0xe9, 0x5f, 0xd8, 0x2d, 0x90, 0x2f, 0x94, 0x17, 0x8f, 0xfc, 0x7a, 0xf1, 0x47, 0xf2, 0x50, 0xb8, 0x06, 0x83, 0x0e, 0x98, 0xe4, 0x45, 0xf3, 0x47, 0xc3, 0x4c, 0xaa, 0x28, 0xb0, 0x01, 0x9d, 0x40, 0x77, 0xf5, 0x7a, 0xd5, 0x5e, 0xd2, 0x7d};
    SEL sel = NSSelectorFromString(jqsDecodeString(bytes, 66, -0x75, -4));
    id manager = jqsSceneManager();
    NSString *identifier = [item.scene identifier];
    if (identifier && [manager respondsToSelector:sel]) {
        item.underLock = ((id (*)(id, SEL, id, id))objc_msgSend)(manager, sel, identifier, @"gracesplit-task");
    }
}

NSInteger jqsPickOrientation(_JQS573996df *item, NSInteger hostOrientation) {
    if (item.splitRole) {
        item.hostSeen = hostOrientation;
        return jqsSplitOrientationForItem(item);
    }
    id clientSettings = [item.scene clientSettings];
    NSUInteger mask = 2;
    if ([clientSettings respondsToSelector:@selector(supportedInterfaceOrientations)]) {
        NSUInteger supported = [clientSettings supportedInterfaceOrientations];
        if (supported) {
            mask = supported;
        }
    }
    NSInteger asked = [clientSettings respondsToSelector:@selector(interfaceOrientation)]
        ? [clientSettings interfaceOrientation] : 0;
    NSInteger current = item.orientation;
    NSInteger picked;
    if (asked == item.askedSeen) {
        picked = current;
        if (item.hostSeen != hostOrientation && jqsOrientationInMask(hostOrientation, mask)) {
            picked = hostOrientation;
        }
    } else if (jqsOrientationInMask(asked, mask)) {
        picked = asked;
    } else {
        picked = current;
        if (item.hostSeen != hostOrientation && jqsOrientationInMask(hostOrientation, mask)) {
            picked = hostOrientation;
        }
    }
    if (!jqsOrientationInMask(picked, mask)) {
        if (jqsOrientationInMask(hostOrientation, mask)) {
            picked = hostOrientation;
        } else {
            picked = 1;
            for (NSInteger candidate = 1; candidate < 5; candidate++) {
                if (jqsOrientationInMask(candidate, mask)) {
                    picked = candidate;
                    break;
                }
            }
        }
    }
    item.askedSeen = asked;
    item.hostSeen = hostOrientation;
    if (!jqsOrientationInMask(picked, mask)) {
        picked = 1;
    }
    return picked;
}

void jqsApplyOrientation(_JQS573996df *item) {
    NSString *identifier = [item.scene identifier];
    NSInteger extra = jqsDeviceOrientationForItem(item);
    if (identifier) {
        jqsSceneOrientations[identifier] = @(item.orientation);
        if (!jqsSceneDeviceOrientations) {
            jqsSceneDeviceOrientations = [NSMutableDictionary dictionary];
        }
        if (extra == 0) {
            [jqsSceneDeviceOrientations removeObjectForKey:identifier];
        } else {
            jqsSceneDeviceOrientations[identifier] = @(extra);
        }
    }
    @synchronized (jqsTouchBundles) {
        jqsTouchOrientations[item.bundleId] = @(item.orientation);
    }
    NSInteger orientation = item.orientation;
    [item.scene updateSettingsWithBlock:^(id settings) {
        jqsUpdateSceneOrientation(orientation, extra, settings);
        (void)settings;
    }];
}

void jqsBuildFloatWindow(CGPoint spot, _JQS573996df *item) {
    item.sceneView = jqsMakeSceneView(item);
    id scene = [jqsSceneManager() windowScene];
    _JQS0d5e4b2e *window = (_JQS0d5e4b2e *)jqsWindowWithScene(_JQS0d5e4b2e.class, scene);
    window.windowLevel = UIWindowLevelStatusBar + 20.0;
    window.backgroundColor = UIColor.clearColor;
    window.layer.shadowColor = UIColor.blackColor.CGColor;
    window.layer.shadowOpacity = 0.35;
    window.layer.shadowRadius = 14.0;
    window.layer.shadowOffset = CGSizeMake(0, 6.0);
    item.window = window;
    _JQSe8418aa5 *content = [_JQSe8418aa5 new];
    [window addSubview:content];
    item.content = content;
    UIView *clip = [UIView new];
    clip.backgroundColor = UIColor.systemBackgroundColor;
    clip.layer.cornerRadius = 16.0;
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.clipsToBounds = YES;
    clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [content addSubview:clip];
    [clip addSubview:item.sceneView];
    item.clip = clip;
    item.targets = [NSMutableArray array];
    __weak _JQS573996df *weakItem = item;
    window.onTouchDown = ^{
        jqsTouchDownItem(weakItem);
    };
    NSString *bundleId = item.bundleId;
    _JQS61912705 *focusTarget = [_JQS61912705 new];
    focusTarget.block = ^{
        // 0.8.38：交还系统前台开全屏（原生手势可退出）
        jqsOpenNativeFullscreen(bundleId);
    };
    _JQS61912705 *closeTarget = [_JQS61912705 new];
    closeTarget.block = ^{
        jqsCloseBundle(bundleId);
    };
    __block CGPoint dragStartPoint = CGPointZero;
    __block CGPoint dragStartSpot = CGPointZero;
    __block BOOL dragFlag = NO;
    _JQS61912705 *dragTarget = [_JQS61912705 new];
    dragTarget.block = (void (^)(void))^(UIGestureRecognizer *gesture) {
        jqsDragItem(weakItem, bundleId, &dragStartPoint, &dragStartSpot, &dragFlag, gesture);
    };
    _JQS61912705 *resizeTarget0 = jqsMakeResizeTarget(item, NO);
    _JQS61912705 *resizeTarget1 = jqsMakeResizeTarget(item, YES);
    __block double pinchStartScale = 0;
    __block CGPoint pinchStartSpot = CGPointZero;
    __block double pinchAnchorX = 0;
    __block double pinchAnchorY = 0;
    __block CGPoint pinchStartPoint = CGPointZero;
    __block double pinchLook = 0;
    _JQS61912705 *pinchTarget = [_JQS61912705 new];
    pinchTarget.block = (void (^)(void))^(UIGestureRecognizer *gesture) {
        jqsPinchItem(weakItem, bundleId, &pinchStartScale, &pinchStartSpot, &pinchAnchorX,
                  &pinchAnchorY, &pinchStartPoint, &pinchLook, gesture);
    };
    [item.targets addObject:pinchTarget];
    _JQS61912705 *minimizeTarget = [_JQS61912705 new];
    minimizeTarget.block = ^{
        jqsMinimizeBundle(bundleId);
    };
    [item.targets addObjectsFromArray:@[focusTarget, closeTarget, dragTarget,
                                        resizeTarget0, resizeTarget1, minimizeTarget]];
    SEL iconSel = sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:iconSel]) {
        item.iconImage = ((UIImage *(*)(id, SEL, NSString *, NSInteger, CGFloat))objc_msgSend)(
            UIImage.class, iconSel, bundleId, 2, UIScreen.mainScreen.scale);
    }
    _JQS61912705 *grabberTapTarget = [_JQS61912705 new];
    grabberTapTarget.block = ^{
        jqsToggleControls(weakItem);
    };
    [item.targets addObject:grabberTapTarget];
    _JQSe4c26db8 *grabber = [_JQSe4c26db8 new];
    grabber.translatesAutoresizingMaskIntoConstraints = NO;
    grabber.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    UIImageView *dots = [[UIImageView alloc] initWithImage:jqsDotsImage(11.0)];
    dots.translatesAutoresizingMaskIntoConstraints = NO;
    dots.userInteractionEnabled = NO;
    dots.tintColor = UIColor.systemGrayColor;
    [grabber addSubview:dots];
    item.dots = dots;
    [grabber addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:dragTarget
                                                                          action:@selector(fire:)]];
    [grabber addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:grabberTapTarget
                                                                          action:@selector(fire:)]];
    _JQS61912705 *grabberLongTarget = [_JQS61912705 new];
    grabberLongTarget.block = (void (^)(void))^(UILongPressGestureRecognizer *gesture) {
        jqsLongPressDrag(weakItem, gesture);
    };
    [item.targets addObject:grabberLongTarget];
    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:grabberLongTarget action:@selector(fire:)];
    longPress.minimumPressDuration = 0.35;
    [grabber addGestureRecognizer:longPress];
    [content addSubview:grabber];
    item.grabber = grabber;
    UIView *controls = [UIView new];
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    controls.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    controls.hidden = YES;
    controls.alpha = 0;
    _JQS61912705 *splitTarget = [_JQS61912705 new];
    splitTarget.block = ^{
        jqsSplitButtonTapped(bundleId);
    };
    [item.targets addObject:splitTarget];
    UIButton *closeButton = jqsControlButton([UIColor colorWithRed:1.0 green:0.37 blue:0.34 alpha:1.0],
                                       @"xmark", closeTarget);
    UIButton *minimizeButton = jqsControlButton([UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:1.0],
                                          @"minus", minimizeTarget);
    item.minimizeButton = minimizeButton;
    UIButton *focusButton = jqsControlButton([UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1.0],
                                       @"viewfinder", focusTarget);
    UIButton *splitButton = jqsControlButton([UIColor colorWithRed:0.25 green:0.56 blue:1.0 alpha:1.0],
                                       @"rectangle.split.2x1", splitTarget);
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[closeButton, minimizeButton,
                                                                          focusButton, splitButton]];
    stack.spacing = 2.0;
    stack.distribution = UIStackViewDistributionFillEqually;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [controls addSubview:stack];
    [controls addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:dragTarget
                                                                           action:@selector(fire:)]];
    [content addSubview:controls];
    item.controls = controls;
    UIView *overlay = [UIView new];
    overlay.userInteractionEnabled = NO;
    NSMutableArray *arcs = [NSMutableArray array];
    NSMutableArray *grips = [NSMutableArray array];
    for (NSUInteger i = 0; i < 2; i++) {
        _JQSe4c26db8 *grip = [_JQSe4c26db8 new];
        grip.translatesAutoresizingMaskIntoConstraints = NO;
        grip.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
        CAShapeLayer *arc = [CAShapeLayer layer];
        CGFloat centerX = i == 0 ? 18.0 : 16.0;
        CGFloat start = i == 0 ? 0.1 : 1.6707963267948966;
        CGFloat end = i == 0 ? 1.4707963267948965 : 3.041592653589793;
        UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(centerX, 18.0)
                                                            radius:11.0
                                                        startAngle:start
                                                          endAngle:end
                                                         clockwise:YES];
        arc.path = path.CGPath;
        arc.fillColor = NULL;
        arc.strokeColor = UIColor.systemGrayColor.CGColor;
        arc.lineWidth = 4.0;
        arc.lineCap = kCALineCapRound;
        arc.opacity = 0;
        [overlay.layer addSublayer:arc];
        [arcs addObject:arc];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:(i == 0 ? resizeTarget0 : resizeTarget1) action:@selector(fire:)];
        pan.cancelsTouchesInView = NO;
        [grip addGestureRecognizer:pan];
        grip.onTouch = ^(BOOL touching) {
            jqsArcsVisibilityChanged(weakItem, touching);
        };
        [content addSubview:grip];
        [grips addObject:grip];
    }
    item.arcs = arcs;
    overlay.frame = content.bounds;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [content insertSubview:overlay aboveSubview:clip];
    _JQSe4c26db8 *cover = [_JQSe4c26db8 new];
    cover.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    cover.frame = content.bounds;
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.hidden = YES;
    [cover addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:dragTarget
                                                                        action:@selector(fire:)]];
    _JQS61912705 *coverTapTarget = [_JQS61912705 new];
    coverTapTarget.block = ^{
        jqsHomeButtonTapped(weakItem);
    };
    [item.targets addObject:coverTapTarget];
    [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:coverTapTarget
                                                                        action:@selector(fire:)]];
    [content insertSubview:cover aboveSubview:overlay];
    item.cover = cover;
    cover.onTouch = ^(BOOL touching) {
        jqsItemAction(weakItem, touching);
    };
    NSArray *colors = jqsIconColors(item.iconImage);
    CALayer *ring = [CALayer layer];
    ring.hidden = YES;
    ring.opacity = 0.8;
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.type = kCAGradientLayerConic;
    gradient.startPoint = CGPointMake(0.5, 0.5);
    gradient.endPoint = CGPointMake(1.0, 0.5);
    gradient.colors = @[(id)[colors[0] CGColor],
                        (id)[colors[1] CGColor],
                        (id)[colors[0] colorWithAlphaComponent:0.2].CGColor,
                        (id)[colors[0] colorWithAlphaComponent:0.2].CGColor];
    gradient.locations = @[@0, @0.45, @0.75, @1];
    [ring addSublayer:gradient];
    CAShapeLayer *ringMask = [CAShapeLayer layer];
    ringMask.fillColor = NULL;
    ringMask.strokeColor = UIColor.blackColor.CGColor;
    ring.mask = ringMask;
    [overlay.layer insertSublayer:ring atIndex:0];
    item.ring = ring;
    item.ringMask = ringMask;
    item.ringGradient = gradient;
    UIView *grip0 = grips[0];
    UIView *grip1 = grips[1];
    _JQSe4c26db8 *pinchGrip = [_JQSe4c26db8 new];
    pinchGrip.translatesAutoresizingMaskIntoConstraints = NO;
    pinchGrip.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    [pinchGrip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:pinchTarget
                                                                           action:@selector(fire:)]];
    [content addSubview:pinchGrip];
    UIView *homeBar = [UIView new];
    homeBar.translatesAutoresizingMaskIntoConstraints = NO;
    homeBar.userInteractionEnabled = NO;
    homeBar.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.75];
    homeBar.layer.cornerRadius = 2.0;
    homeBar.layer.borderWidth = 0.5;
    homeBar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    [content insertSubview:homeBar aboveSubview:overlay];
    item.gripSizes = @[[grip0.widthAnchor constraintEqualToConstant:42.0],
                       [grip0.heightAnchor constraintEqualToConstant:42.0],
                       [grip1.widthAnchor constraintEqualToConstant:42.0],
                       [grip1.heightAnchor constraintEqualToConstant:42.0],
                       [pinchGrip.heightAnchor constraintEqualToConstant:42.0]];
    [NSLayoutConstraint activateConstraints:item.gripSizes];
    item.chrome = @[grabber, grip0, grip1, pinchGrip, homeBar];
    item.stripHeight = [grabber.heightAnchor constraintEqualToConstant:48.0];
    item.dotsY = [dots.centerYAnchor constraintEqualToAnchor:content.topAnchor constant:10.0];
    [NSLayoutConstraint activateConstraints:@[
        [grabber.topAnchor constraintEqualToAnchor:content.topAnchor constant:-28.0],
        [grabber.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [grabber.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        item.stripHeight,
        [dots.centerXAnchor constraintEqualToAnchor:grabber.centerXAnchor],
        item.dotsY,
        [controls.centerYAnchor constraintEqualToAnchor:dots.centerYAnchor],
        [controls.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:controls.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:controls.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:controls.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:controls.bottomAnchor],
        [stack.widthAnchor constraintEqualToConstant:168.0],
        [stack.heightAnchor constraintEqualToConstant:24.0],
        [grip0.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:28.0],
        [grip0.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:28.0],
        [grip1.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:-28.0],
        [grip1.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:28.0],
        [pinchGrip.leadingAnchor constraintEqualToAnchor:grip1.trailingAnchor],
        [pinchGrip.trailingAnchor constraintEqualToAnchor:grip0.leadingAnchor],
        [pinchGrip.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:28.0],
        [homeBar.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [homeBar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-4.0],
        [homeBar.widthAnchor constraintEqualToAnchor:content.widthAnchor multiplier:0.3],
        [homeBar.heightAnchor constraintEqualToConstant:4.0],
    ]];
    item.wantScale = jqsPrefFloatScale;
    JQSWindowLayout geom = jqsWindowGeom(window);
    item.spot = CGPointMake(spot.x / geom.fields[0], spot.y / geom.fields[1]);
    jqsLayoutFloatWindow(item);
    jqsRaiseItem(item);
    Class managerClass = NSClassFromString(jqsGestureManagerClassName());
    id manager = [managerClass respondsToSelector:@selector(sharedInstance)]
        ? [managerClass sharedInstance] : nil;
    id gestureWindow = [manager respondsToSelector:@selector(windowForSystemGestures)]
        ? [manager windowForSystemGestures] : nil;
    id gestureView = gestureWindow;
    if ([gestureWindow respondsToSelector:@selector(_systemGestureView)]) {
        gestureView = [gestureWindow _systemGestureView];
    }
    if ([gestureView isKindOfClass:UIView.class]) {
        struct {
            UIGestureRecognizer *__strong *slot;
            Class cls;
        } recognizers[] = {
            {&jqsTapGestureRecognizer, _JQSd8d8a8fa.class},
            {&jqsSplitGestureRecognizer, _JQS20f87281.class},
            {&jqsEdgeGestureRecognizer, _JQS5693c548.class},
        };
        for (NSUInteger i = 0; i < 3; i++) {
            UIGestureRecognizer *recognizer = *recognizers[i].slot;
            if (recognizer.view != gestureView) {
                [recognizer.view removeGestureRecognizer:recognizer];
                if (!recognizer) {
                    recognizer = [[recognizers[i].cls alloc] initWithTarget:nil action:nil];
                    *recognizers[i].slot = recognizer;
                    recognizer.cancelsTouchesInView = NO;
                    recognizer.delaysTouchesBegan = NO;
                    recognizer.delaysTouchesEnded = NO;
                }
                [gestureView addGestureRecognizer:recognizer];
            }
        }
    }
    window.hidden = NO;
    window.transform = CGAffineTransformMakeScale(0.6, 0.6);
    window.alpha = 0;
    [UIView animateWithDuration:0.25 delay:0 options:0x20000 animations:^{
        jqsResetView(window);
    } completion:nil];
}
