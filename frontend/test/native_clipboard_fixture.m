#import <AppKit/AppKit.h>

// A deterministic receiver; these tests never touch NSPasteboard.generalPasteboard.
@interface BridgeClipboardFixture : NSObject
@property int variant;
@end
@implementation BridgeClipboardFixture
- (NSData *)dataForType:(NSString *)type {
  if (self.variant == 2) return [NSData data];
  if (self.variant == 3) return [NSMutableData dataWithLength:8 * 1024 * 1024 + 1];
  if (self.variant == 0 && [type isEqualToString:@"public.png"]) {
    return [[NSData alloc] initWithBase64EncodedString:@"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=" options:0];
  }
  if (self.variant == 1 && [type isEqualToString:@"public.tiff"]) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:1 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:4 bitsPerPixel:32];
    memset(bitmap.bitmapData, 255, 4);
    return [bitmap representationUsingType:NSBitmapImageFileTypeTIFF properties:@{}];
  }
  return nil;
}
@end
void *bridge_clipboard_fixture(int variant) {
  BridgeClipboardFixture *fixture = [BridgeClipboardFixture new];
  fixture.variant = variant;
  return (void *)CFBridgingRetain(fixture);
}
void bridge_clipboard_fixture_release(void *fixture) {
  id object = CFBridgingRelease(fixture);
  (void)object;
}
