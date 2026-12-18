#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// NativeCallable.listener posts the result to Dart. The JSON buffer must remain
// valid after the AppKit completion handler has returned.
void bridge_pick_images(void (*complete)(char *)) {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = YES;
    panel.allowedContentTypes = @[UTTypePNG, UTTypeJPEG, UTTypeGIF, UTTypeWebP];
    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
      if (response != NSModalResponseOK) {
        complete(NULL);
        return;
      }
      NSMutableArray<NSString *> *paths = [NSMutableArray array];
      for (NSURL *url in panel.URLs) {
        if (url.isFileURL) [paths addObject:url.path];
      }
      NSData *data = [NSJSONSerialization dataWithJSONObject:paths options:0 error:nil];
      NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
      complete(json ? strdup(json.UTF8String) : NULL);
    };
    NSWindow *window = NSApp.keyWindow;
    if (window) {
      [panel beginSheetModalForWindow:window completionHandler:finish];
    } else {
      [panel beginWithCompletionHandler:finish];
    }
  });
}
