//
//  IconServices.m
//  LiveContainer
//
//  Created by s s on 2026/1/15.
//

@import UIKit;
@import ObjectiveC;
@import UniformTypeIdentifiers;
#include <dlfcn.h>
#import "LCUtils.h"

#define PrivClass(name) ((Class)objc_lookUpClass(#name))

@interface IFColor : NSObject
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (instancetype)initWithCGColor:(CGColorRef)color;
@end

@interface IFBundle : NSObject
- (instancetype)initWithURL:(NSURL*)url;
- (NSDictionary*)iconDictionary;
@end

@interface IFImage : NSObject
- (CGImageRef)CGImage;
@end

@interface ISImageDescriptor : NSObject
@property (nonatomic, assign, readwrite) NSInteger appearance;
@property (nonatomic, assign, readwrite) NSInteger appearanceVariant NS_AVAILABLE_IOS(18_0);
@property (nonatomic, assign, readwrite) NSUInteger specialIconOptions NS_AVAILABLE_IOS(18_0);
@property (nonatomic, assign, readwrite) BOOL drawBorder;
@property (nonatomic, assign, readwrite) BOOL shouldApplyMask;
@property (atomic, assign, readwrite) BOOL ignoreCache;
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, strong, readwrite) IFColor *tintColor;
@property (nonatomic, assign, readwrite) NSUInteger variantOptions;
+ (instancetype)imageDescriptorNamed:(NSString *)name;
@end

@interface ISIcon : NSObject
- (CGImageRef)CGImageForImageDescriptor:(ISImageDescriptor *)imageDescriptor;
- (instancetype)initWithType:(NSString *)type;
- (id)prepareImageForDescriptor:(ISImageDescriptor *)imageDescriptor;
@end

@interface ISImageDescriptor (Sized)
- (instancetype)initWithSize:(CGSize)size scale:(CGFloat)scale;
@end

// What prepareImageForDescriptor: returns.
@interface ISImageResult : NSObject
- (CGImageRef)CGImage;
- (BOOL)placeholder;
@end

@interface ISConcreteIcon : ISIcon
@end

@interface ISBundleIcon : ISIcon

@property (readonly) NSString *tag;
@property (readonly) NSString *tagClass;
@property (readonly) NSString *type;
@property (readonly) NSURL *url;

+ (bool)supportsSecureCoding;

- (double)_aspectRatio;
- (id)_makeAppResourceProvider;
- (id)_makeDocumentResourceProvider;
- (id)description;
- (void)encodeWithCoder:(id)arg1;
- (id)initWithBundleURL:(id)arg1;
- (id)initWithBundleURL:(id)arg1 fileExtension:(id)arg2;
- (id)initWithBundleURL:(id)arg1 type:(id)arg2;
- (id)initWithBundleURL:(id)arg1 type:(id)arg2 tag:(id)arg3 tagClass:(id)arg4;
- (id)initWithCoder:(id)arg1;
- (id)makeResourceProvider;
- (id)tag;
- (id)tagClass;
- (id)type;
- (id)url;

@end

@interface ISGenerationRequest : NSObject
@property (retain) ISConcreteIcon *icon;
@property (retain) ISImageDescriptor *imageDescriptor;
@property unsigned long long lsDatabaseSequenceNumber;
@property (retain) NSUUID *lsDatabaseUUID;

+ (bool)supportsSecureCoding;

- (id)_decorationRecipeKeyFromType:(id)arg1;
- (void)encodeWithCoder:(id)arg1;
- (id)generateImage;
- (id)generateImageReturningRecordIdentifiers:(id*)arg1;
- (id)icon;
- (id)imageDescriptor;
- (id)init;
- (id)initWithCoder:(id)arg1;
- (unsigned long long)lsDatabaseSequenceNumber;
- (id)lsDatabaseUUID;
- (void)setIcon:(ISConcreteIcon*)arg1;
- (void)setImageDescriptor:(ISImageDescriptor*)arg1;
- (void)setLsDatabaseSequenceNumber:(unsigned long long)arg1;
- (void)setLsDatabaseUUID:(NSUUID*)arg1;

@end

@interface ISRecordResourceProvider : NSObject
-(id)initWithRecord:(id)arg1 options:(unsigned long long)arg2 ;
-(void)resolveResources;
-(id)suggestedRecipe;
-(void)setSuggestedRecipe:(id)suggestedRecipe;
-(void)setResourceType:(NSUInteger)type;
-(void)setIconShape:(NSUInteger)type; // below ios 17
@end

@interface ISBundleResourceProvider : NSObject
- (id)initWithBundle:(id)arg1 options:(unsigned long long)arg2;
@end

@interface ISiOSAppRecipe : NSObject
- (instancetype)init;
@end


@interface LSApplicationRecordFake : NSObject
@property NSBundle* bundle;
@end

@interface UIImageAsset(private)
+(instancetype)_dynamicAssetNamed:(NSString*)arg1 generator:(UIImage* (^)(UIImageAsset *asset, UIImageConfiguration *config, UIImage *image))arg2 ;
@end

@interface UIImageConfiguration(private)
+(instancetype)_unspecifiedConfiguration;
@end


@implementation LSApplicationRecordFake
- (instancetype)initWithBundle:(NSBundle *)bundle {
    self.bundle = bundle;
    return self;
}
- (BOOL)_is_canProvideIconResources {
    return YES;
}
- (NSDictionary *)iconDictionary {
    IFBundle* ifBundle = [[PrivClass(IFBundle) alloc] initWithURL:self.bundle.bundleURL];
    return [ifBundle iconDictionary];
}
- (NSURL *)iconResourceBundleURL {
    return self.bundle.bundleURL;
}
- (NSData *)persistentIdentifier {
    return [NSData data];
}
- (NSUInteger) _IS_platformToIFPlatform {
    return 4;
}
- (id)appClipMetadata {
    return nil;
}

-(BOOL)isKindOfClass:(Class)aClass {
    const char* className = class_getName(aClass);
    if(strcmp(className, "LSBundleRecord") == 0) {
        return true;
    } else if (strcmp(className, "LSApplicationRecord") == 0) {
        return true;
    } else {
        return [super isKindOfClass:aClass];
    }
}

-(id)initWithURL:(id)arg1 allowPlaceholder:(BOOL)arg2 error:(id*)arg3 {
    return nil;
}

- (int)developerType {
    return 0;
}

@end


NSMutableSet<ISBundleIcon*>* iconsNeedToGenerateOriginalIcon;
@interface ISBundleIconFake : NSObject
@end

@implementation ISBundleIconFake

- (id)makeResourceProvider {
    NSURL* url = [(ISBundleIcon*)self url];
    NSBundle* bundle = [[NSBundle alloc] initWithURL:url];
    
    if([iconsNeedToGenerateOriginalIcon containsObject:(ISBundleIcon *)self]) {
//        return [[PrivClass(ISBundleResourceProvider) alloc] initWithBundle:bundle options:0];
        return [self makeResourceProviderOrignal];
    }
    
    // to make IconServices generate an app icon, we need ISRecordResourceProvider instead of ISBundleResourceProvider, but it requires a LSApplicationRecord, so we create a fake LSApplicationRecordFake with necessary methods to make it initialize correctly
    LSApplicationRecordFake* record = [[LSApplicationRecordFake alloc] initWithBundle:bundle];
    ISRecordResourceProvider* provider = [[PrivClass(ISRecordResourceProvider) alloc] initWithRecord:record options:0];
    
    if(@available(iOS 17.0, *)) {
        // set suggestedRecipe so -[ISRecipeFactory _recipe] skips all checks and directly use ISiOSAppRecipe
        [provider setSuggestedRecipe:[[PrivClass(ISiOSAppRecipe) alloc] init]];
        [provider setResourceType:1];
    } else {
        // force IconShape to 7 so a ISiOSAppRecipe will eventually generate in -[ISGenerationRequest generateImageReturningRecordIdentifiers:]
        // 0x1a04c116c(x26, &sel_setShape:, 0x1a04c116c(x0_37, &sel_iconShape))
        // shape - 1 > 5 -> ISiOSAppRecipe
        [provider setIconShape:7];
    }
    return provider;
}

- (id)makeResourceProviderOrignal {
    return nil;
}

@end

@interface IFBundleFake : NSObject
@end

@implementation IFBundleFake
- (NSUInteger)platform {
    return 4;
}
@end

BOOL saveCGImage(CGImageRef image, NSURL *url) {
    // 1. Define the file type (PNG is lossless)
    // For older systems, use kUTTypePNG
    CFStringRef type = (__bridge CFStringRef)(UTTypePNG.identifier);

    // 2. Create the image destination
    // We specify the URL, the file type, and a count of 1 image
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, type, 1, NULL);
    
    if (!destination) {
        NSLog(@"Failed to create image destination");
        return NO;
    }

    // 3. Add the image to the destination
    // The third parameter is for options (like metadata or compression settings)
    CGImageDestinationAddImage(destination, image, NULL);

    // 4. Finalize the writing process
    BOOL success = CGImageDestinationFinalize(destination);
    
    // 5. Release the destination (Core Foundation objects require manual release)
    CFRelease(destination);
    
    return success;
}

CGImageRef loadCGImageFromURL(NSURL *url) {
    // 1. Create an image source from the URL
    // Passing NULL for options; you can pass a dictionary to hint at the file type
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    
    if (!source) {
        NSLog(@"Failed to create image source at: %@", url);
        return NULL;
    }

    // 2. Create the CGImage from the source at index 0
    // (Index 0 is the standard for single-image files like PNG/JPG)
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    
    // 3. Cleanup the source
    // Even though we created the image, we must release the source reference
    CFRelease(source);
    
    if (!image) {
        NSLog(@"Failed to create image from source");
        return NULL;
    }

    // Note: The caller is responsible for calling CFRelease(image) when finished!
    return image;
}

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString*)identifier;
- (NSURL*)bundleURL;
- (NSData*)iconDataForVariant:(NSUInteger)variant;
@end

@interface UIImage (NCSystemAppIconPrivate)
+ (instancetype)_applicationIconImageForBundleIdentifier:(NSString*)bundleIdentifier format:(NSInteger)format scale:(CGFloat)scale;
@end

static int NCCompareLuminance(const void* a, const void* b) {
    float x = *(const float*)a, y = *(const float*)b;
    return (x > y) - (x < y);
}

/// Rejects the blank / black-bordered / monochrome placeholder variants
/// IconServices can hand back for a system bundle it cannot resolve. Samples
/// the image down to 32x32 and requires a solid centre plus real tonal spread.
/// The strict gear thresholds additionally describe a silver gear on a dark
/// tile; colourful marks such as the App Store are judged on spread alone, or
/// their blue/dark variants could be rejected and fall back to light.
static BOOL NCSystemIconUsable(UIImage* image, BOOL strictGear) {
    CGImageRef cgImage = image.CGImage;
    if(!cgImage || CGImageGetWidth(cgImage) < 40 || CGImageGetHeight(cgImage) < 40) {
        return NO;
    }
    const size_t side = 32;
    const size_t count = side * side;
    uint8_t pixels[32 * 32 * 4] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, side, side, 8, side * 4, colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if(!context) {
        return NO;
    }
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), cgImage);
    CGContextRelease(context);

    float centerAlpha = 0;
    for(size_t y = side / 2 - 1; y <= side / 2; y++) {
        for(size_t x = side / 2 - 1; x <= side / 2; x++) {
            centerAlpha += pixels[(y * side + x) * 4 + 3] / 255.0f;
        }
    }
    if(centerAlpha / 4 <= 0.95f) {
        return NO;
    }

    float luminance[32 * 32];
    size_t bright = 0, dark = 0;
    for(size_t i = 0; i < count; i++) {
        const uint8_t* pixel = pixels + i * 4;
        float value = (0.2126f * pixel[0] + 0.7152f * pixel[1]
                       + 0.0722f * pixel[2]) / 255.0f;
        luminance[i] = value;
        if(value > 0.65f) bright++;
        if(value < 0.45f) dark++;
    }
    qsort(luminance, count, sizeof(float), NCCompareLuminance);
    float p5 = luminance[(size_t)(0.05 * (count - 1))];
    float p95 = luminance[(size_t)(0.95 * (count - 1))];
    float brightFraction = (float)bright / count;
    float darkFraction = (float)dark / count;
    // A blank/placeholder tile has almost no tonal spread. iOS 27's
    // redesigned glass tiles (a dark gear on a near-flat field, or a deep
    // blue App Store mark) have a narrower spread than the old silver gear,
    // so the bar is low: only a genuinely flat placeholder is refused.
    if(p95 - p5 <= 0.08f) {
        return NO;
    }
    if(!strictGear) {
        // Colourful system marks only need contrast; the gear-specific
        // bright/dark shares below assume a monochrome silver-on-dark icon.
        return YES;
    }
    // The gear must carry some bright metal and the tile some dark ground,
    // but the fractions are loose enough for the iOS 27 glass redesign.
    return brightFraction >= 0.005f && brightFraction <= 0.85f
        && darkFraction > 0.01f;
}

@implementation UIImage(LiveContainer)
+ (instancetype)graphicIconOfType:(NSString *)type size:(CGFloat)size dark:(BOOL)dark {
    if(!dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY|RTLD_GLOBAL)) {
        return nil;
    }
    // ISTypeIcon is the icon of a type, as Settings asks for one.
    Class iconClass = PrivClass(ISTypeIcon);
    Class descriptorClass = PrivClass(ISImageDescriptor);
    if(![iconClass instancesRespondToSelector:@selector(initWithType:)] ||
       ![iconClass instancesRespondToSelector:@selector(prepareImageForDescriptor:)] ||
       ![descriptorClass instancesRespondToSelector:@selector(initWithSize:scale:)]) {
        return nil;
    }
    // The type's ISGraphicIconConfiguration in MobileCoreTypes, a symbol on a
    // shaded tile, drawn as Settings draws its rows' icons.
    ISIcon* icon = [[iconClass alloc] initWithType:type];
    ISImageDescriptor* descriptor = [[descriptorClass alloc] initWithSize:CGSizeMake(size, size) scale:UIScreen.mainScreen.scale];
    if(@available(iOS 16.0, *)) {
        descriptor.appearance = dark ? 1 : 0;
    }
    ISImageResult* image = [icon prepareImageForDescriptor:descriptor];
    if(!image || ([image respondsToSelector:@selector(placeholder)] && [image placeholder])) {
        return nil;
    }
    CGImageRef imageRef = [image CGImage];
    if(!imageRef) {
        return nil;
    }
    return [UIImage imageWithCGImage:imageRef scale:descriptor.scale orientation:UIImageOrientationUp];
}

+ (instancetype)generateIconForBundleURL:(NSURL*)url style:(GeneratedIconStyle)style hasBorder:(BOOL)hasBorder {
    return [self generateIconForBundleURL:url style:style hasBorder:hasBorder specialIconOptions:2];
}

+ (instancetype)generateIconForBundleURL:(NSURL*)url
                                   style:(GeneratedIconStyle)style
                               hasBorder:(BOOL)hasBorder
                      specialIconOptions:(NSUInteger)specialIconOptions {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iconsNeedToGenerateOriginalIcon = [NSMutableSet new];
        
        void* handle = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY|RTLD_GLOBAL);
        assert(handle);

        Class isBundleClass = PrivClass(ISBundleIcon);
        Method originalGetProviderMethod = class_getInstanceMethod(isBundleClass, @selector(makeResourceProvider));
        class_addMethod(isBundleClass, @selector(makeResourceProviderOrignal), method_getImplementation(originalGetProviderMethod), method_getTypeEncoding(originalGetProviderMethod));
        method_exchangeImplementations(originalGetProviderMethod, class_getInstanceMethod(ISBundleIconFake.class, @selector(makeResourceProvider)));

        // stop IFBundle from trying to connect to lsd database
        method_exchangeImplementations(class_getInstanceMethod(PrivClass(IFBundle), @selector(platform)), class_getInstanceMethod(IFBundleFake.class, @selector(platform)));
        // stop LSBundleIcon from trying to connect to lsd database
        method_exchangeImplementations(class_getInstanceMethod(PrivClass(LSApplicationRecord), @selector(initWithURL:allowPlaceholder:error:)), class_getInstanceMethod(LSApplicationRecordFake.class, @selector(initWithURL:allowPlaceholder:error:)));
    });
    
    if(@available(iOS 18.0, *)) {
        
    } else {
        style = 0;
    }
    
    ISBundleIcon* icon = [[PrivClass(ISBundleIcon) alloc] initWithBundleURL:url];
    ISImageDescriptor *descriptor = [PrivClass(ISImageDescriptor) imageDescriptorNamed:@"com.apple.IconServices.ImageDescriptor.HomeScreen"];
    
    ISGenerationRequest* request = [[PrivClass(ISGenerationRequest) alloc] init];
    [request setIcon:(ISConcreteIcon*)icon];
    [request setImageDescriptor:descriptor];
    

    descriptor.ignoreCache = YES;
    descriptor.scale = UIScreen.mainScreen.scale;
    descriptor.variantOptions = 0;

    if (@available(iOS 16.0, *)) {
        // 0 = light mode, 1 = dark mode
        if(style == 1) {
            descriptor.appearance = 1;
        } else {
            descriptor.appearance = 0;
        }
    }
    if (@available(iOS 18.0, *)) {
        if(@available(iOS 18.2, *)) {
            // 0 = normal, 2 = tinted mode, 3 = liquid glass (gray scale)
            descriptor.appearanceVariant = 0;
        }
        descriptor.specialIconOptions = specialIconOptions;
    }
    
    descriptor.drawBorder = hasBorder;
    descriptor.shouldApplyMask = hasBorder;
    
    if(style == Original) {
        [iconsNeedToGenerateOriginalIcon addObject:icon];
    }
    
    IFImage* ifImage = [request generateImageReturningRecordIdentifiers:nil];
    CGImageRef imageRef = [ifImage CGImage];
    
    if(style == Original) {
        [iconsNeedToGenerateOriginalIcon removeObject:icon];
    }

    if(!imageRef) {
        return nil;
    }
    return [UIImage imageWithCGImage:imageRef];
}

/// The current system artwork for a built-in app (Settings, App Store),
/// resolved by IconServices / LaunchServices rather than from this sandbox.
/// Every route is content-checked so an old, bordered or monochrome variant
/// can never stand in for the real tile; nil lets the SwiftUI drawing show.
+ (instancetype)systemAppIconForBundleIdentifier:(NSString*)bundleIdentifier dark:(BOOL)dark {
    BOOL strictGear = [bundleIdentifier isEqualToString:@"com.apple.Preferences"];
    if(dark) {
        if(@available(iOS 18.0, *)) {
        } else {
            return nil;
        }
    }
    GeneratedIconStyle style = dark ? Dark : Light;

#if !TARGET_OS_SIMULATOR
    if([bundleIdentifier isEqualToString:@"com.apple.Preferences"]) {
        @try {
            NSURL* app = [NSURL fileURLWithPath:@"/Applications/Preferences.app" isDirectory:YES];
            // Match zContainer's working system-icon path exactly: render
            // directly from Preferences.app, without a border and with the
            // normal specialIconOptions (2). The bordered/special-0 variant
            // could return the phone's current appearance for both requests.
            UIImage* image = [UIImage generateIconForBundleURL:app
                                                         style:style
                                                     hasBorder:NO
                                            specialIconOptions:2];
            if(NCSystemIconUsable(image, strictGear)) {
                return image;
            }
        } @catch(NSException* exception) {
        }
    }
#endif

    LSApplicationProxy* proxy = nil;
    @try {
        if(PrivClass(LSApplicationProxy)) {
            dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY|RTLD_GLOBAL);
            Class proxyClass = PrivClass(LSApplicationProxy);
            if([proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
                proxy = [proxyClass applicationProxyForIdentifier:bundleIdentifier];
                NSURL* bundleURL = [proxy respondsToSelector:@selector(bundleURL)] ? [proxy bundleURL] : nil;
                if(bundleURL) {
                    UIImage* image = [UIImage generateIconForBundleURL:bundleURL
                                                                 style:style
                                                             hasBorder:NO
                                                    specialIconOptions:2];
                    if(NCSystemIconUsable(image, strictGear)) {
                        return image;
                    }
                }
            }
        }
    } @catch(NSException* exception) {
    }

    if(!dark) {
        @try {
            if([proxy respondsToSelector:@selector(iconDataForVariant:)]) {
                NSData* data = [proxy iconDataForVariant:2];
                UIImage* image = data ? [UIImage imageWithData:data] : nil;
                if(NCSystemIconUsable(image, strictGear)) {
                    return image;
                }
            }
        } @catch(NSException* exception) {
        }
        @try {
            if([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
                UIImage* image = [UIImage _applicationIconImageForBundleIdentifier:bundleIdentifier
                                                                             format:2
                                                                              scale:UIScreen.mainScreen.scale];
                if(NCSystemIconUsable(image, strictGear)) {
                    return image;
                }
            }
        } @catch(NSException* exception) {
        }
    }
    return nil;
}

@end


/// Mean luminance (0…1) of an icon's opaque pixels, or -1 without an image.
/// Sampled at 32×32 with the corners' transparency ignored, so it reads the
/// artwork itself: a dark-mode tile is markedly darker than its light one.
CGFloat NCImageMeanLuminance(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if(!cgImage) {
        return -1;
    }
    const size_t side = 32;
    const size_t count = side * side;
    uint8_t pixels[32 * 32 * 4] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, side, side, 8, side * 4, colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if(!context) {
        return -1;
    }
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), cgImage);
    CGContextRelease(context);

    CGFloat total = 0;
    size_t counted = 0;
    for(size_t i = 0; i < count; i++) {
        const uint8_t* pixel = pixels + i * 4;
        if(pixel[3] < 64) {
            continue;
        }
        // Premultiplied: undo that so a semi-transparent edge pixel counts
        // for its own colour instead of reading as black.
        CGFloat alpha = pixel[3] / 255.0f;
        CGFloat red = MIN(1.0f, pixel[0] / 255.0f / alpha);
        CGFloat green = MIN(1.0f, pixel[1] / 255.0f / alpha);
        CGFloat blue = MIN(1.0f, pixel[2] / 255.0f / alpha);
        total += 0.2126f * red + 0.7152f * green + 0.0722f * blue;
        counted++;
    }
    if(counted == 0) {
        return -1;
    }
    return total / counted;
}
