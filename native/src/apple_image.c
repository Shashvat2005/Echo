// Feed ImageIO bytes from the verified file descriptor, never an untrusted URL.
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdint.h>

static int32_t property(CFDictionaryRef dict, CFStringRef key) {
    CFNumberRef number = CFDictionaryGetValue(dict, key);
    int32_t result = 0;
    if (number && CFGetTypeID(number) == CFNumberGetTypeID())
        CFNumberGetValue(number, kCFNumberSInt32Type, &result);
    return result;
}

int echo_heic(const uint8_t *input, size_t length, uint8_t *pixels, size_t capacity, uint32_t *dimensions) {
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, input, (CFIndex)length, kCFAllocatorNull);
    if (!data) return 0;
    CGImageSourceRef source = CGImageSourceCreateWithData(data, NULL);
    CFRelease(data);
    if (!source) return 0;
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    if (!props) { CFRelease(source); return 0; }
    const int32_t w = property(props, kCGImagePropertyPixelWidth);
    const int32_t h = property(props, kCGImagePropertyPixelHeight);
    const int32_t orientation = property(props, kCGImagePropertyOrientation);
    CFRelease(props);
    if (w <= 0 || h <= 0 || (int64_t)w*h > 100000000) { CFRelease(source); return 0; }
    dimensions[2] = orientation >= 5 ? h : w;
    dimensions[3] = orientation >= 5 ? w : h;
    const int32_t bound = 1024;
    CFNumberRef max = CFNumberCreate(NULL, kCFNumberSInt32Type, &bound);
    const void *keys[] = {kCGImageSourceCreateThumbnailFromImageAlways,
                          kCGImageSourceCreateThumbnailWithTransform,
                          kCGImageSourceThumbnailMaxPixelSize};
    const void *values[] = {kCFBooleanTrue, kCFBooleanTrue, max};
    CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 3,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGImageRef frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options);
    CFRelease(options);
    CFRelease(max);
    CFRelease(source);
    if (!frame) return 0;
    size_t width = CGImageGetWidth(frame), height = CGImageGetHeight(frame);
    if (!width || !height || width > 1024 || height > 1024 || width*height*4 > capacity) {
        CGImageRelease(frame);
        return 0;
    }
    CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, width, height, 8, width*4, colors,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colors);
    if (!ctx) { CGImageRelease(frame); return 0; }
    CGContextDrawImage(ctx, CGRectMake(0,0,width,height), frame);
    CGContextRelease(ctx);
    CGImageRelease(frame);
    dimensions[0] = (uint32_t)width;
    dimensions[1] = (uint32_t)height;
    return 1;
}
