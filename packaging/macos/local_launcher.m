#import <AppKit/AppKit.h>
#include <mach-o/dyld.h>
#include <sys/stat.h>
#include <unistd.h>

// Only the local development launcher stays with its own window. The
// installer replaces the whole bundle atomically. Start the new launcher
// from this login session, even if the build came from a detached shell.
static int watchInstallation(NSRunningApplication *client, NSString *outer,
                             NSString *generation, ino_t original) {
  NSString *app = outer.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
  NSString *binary = [outer stringByAppendingPathComponent:@"CodexBridge"];
  while (!client.terminated) {
    @autoreleasepool {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
      struct stat current;
      if (client.terminated || stat(binary.fileSystemRepresentation, &current) ||
          current.st_ino == original || current.st_uid != getuid()) continue;
      NSURL *url = [NSURL fileURLWithPath:app isDirectory:YES];
      if (![[NSBundle bundleWithURL:url].bundleIdentifier isEqualToString:@"dev.codexbridge.local-launcher"]) continue;
      NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
      config.createsNewApplicationInstance = YES;
      config.environment = @{@"CODEX_BRIDGE_REPLACES": generation};
      __block BOOL done = NO, launched = NO;
      [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config
        completionHandler:^(NSRunningApplication *replacement, NSError *error) {
          launched = replacement != nil && error == nil;
          done = YES;
        }];
      NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:15];
      while (!done && limit.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
      }
      if (launched) return 0;
      original = current.st_ino;
    }
  }
  return 0;
}

static NSString *setting(NSString *text, NSString *key, NSString *home) {
  for (NSString *raw in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
    NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([line hasPrefix:@"export "]) line = [line substringFromIndex:7];
    NSString *prefix = [key stringByAppendingString:@"="];
    if (![line hasPrefix:prefix]) continue;
    NSString *value = [[line substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (value.length > 1 && (([value hasPrefix:@"\""] && [value hasSuffix:@"\""]) || ([value hasPrefix:@"'"] && [value hasSuffix:@"'"]))) value = [value substringWithRange:NSMakeRange(1, value.length - 2)];
    value = [value stringByReplacingOccurrencesOfString:@"\\ " withString:@" "];
    value = [value stringByReplacingOccurrencesOfString:@"${HOME}" withString:home];
    value = [value stringByReplacingOccurrencesOfString:@"$HOME" withString:home];
    return [value stringByExpandingTildeInPath];
  }
  return nil;
}

int main(int argc, const char *argv[]) {
 @autoreleasepool {
  char executable[4096]; uint32_t size = sizeof executable;
  if (_NSGetExecutablePath(executable, &size) != 0) return 78;
  NSString *outer = [[[NSString stringWithUTF8String:executable] stringByStandardizingPath] stringByDeletingLastPathComponent];
  NSString *nativeApp = [[outer stringByAppendingPathComponent:@"../Resources/Native.app"] stringByStandardizingPath];
  NSString *native = [nativeApp stringByAppendingPathComponent:@"Contents/MacOS/CodexBridge"];
  NSDictionary *environment = NSProcessInfo.processInfo.environment;
  NSMutableDictionary *launchEnvironment = [NSMutableDictionary dictionary];
  for (NSString *key in @[@"CODEX_BRIDGE_DESKTOP_CONFIG_JSON", @"CODEX_BRIDGE_DESKTOP_CONFIG"]) {
    if (environment[key]) launchEnvironment[key] = environment[key];
  }
  NSString *home = environment[@"HOME"] ?: NSHomeDirectory();
  NSString *config = environment[@"CODEX_BRIDGE_CONFIG_DIR"];
  if (!config.length) config = [(environment[@"XDG_CONFIG_HOME"] ?: [home stringByAppendingPathComponent:@".config"]) stringByAppendingPathComponent:@"codex-bridge"];
  BOOL configured = NO;
  if (!environment[@"CODEX_BRIDGE_DESKTOP_CONFIG_JSON"] && !environment[@"CODEX_BRIDGE_DESKTOP_CONFIG"]) {
   NSString *desktop = [config stringByAppendingPathComponent:@"desktop.json"];
   NSData *data = [NSData dataWithContentsOfFile:desktop];
   if (data) {
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if ([parsed isKindOfClass:NSDictionary.class] || [parsed isKindOfClass:NSArray.class]) {
     setenv("CODEX_BRIDGE_DESKTOP_CONFIG_JSON", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String, 1);
     launchEnvironment[@"CODEX_BRIDGE_DESKTOP_CONFIG_JSON"] = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
     configured = YES;
    }
   }
   if (!configured) {
    NSString *install = environment[@"CODEX_BRIDGE_INSTALL_CONFIG"] ?: [config stringByAppendingPathComponent:@"install.conf"];
    NSString *settings = [NSString stringWithContentsOfFile:install encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    NSString *tokenPath = environment[@"CODEX_BRIDGE_TOKEN_FILE"] ?: setting(settings, @"TOKEN_FILE", home) ?: [config stringByAppendingPathComponent:@"bridge.token"];
    NSString *token = [[NSString stringWithContentsOfFile:tokenPath encoding:NSUTF8StringEncoding error:NULL] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *address = environment[@"CODEX_BRIDGE_CONTROL_ADDR"] ?: setting(settings, @"CONTROL_ADDR", home) ?: @"127.0.0.1:8786";
    if (token.length >= 32) {
     NSDictionary *connection = @{@"id":@"local-desktop", @"name":@"Bridge local", @"baseUrl":[@"http://" stringByAppendingString:address], @"token":token, @"schemaVersion":@3, @"wireGuardEnabled":@NO};
     NSData *json = [NSJSONSerialization dataWithJSONObject:connection options:0 error:NULL];
     if (json) { launchEnvironment[@"CODEX_BRIDGE_DESKTOP_CONFIG_JSON"] = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]; configured = YES; }
    }
   }
  } else { configured = YES; }
  if (argc > 1 && strcmp(argv[1], "--check") == 0) {
   BOOL present = [NSFileManager.defaultManager isExecutableFileAtPath:native];
   printf("Native application: %s; private connection: %s\n", present ? "present" : "missing", configured ? "available" : "not found");
   return present && configured ? 0 : 1;
  }
  NSWorkspaceOpenConfiguration *configuration = NSWorkspaceOpenConfiguration.configuration;
  // Upgrades move the previous app aside. Launch Services can still activate
  // that process by bundle ID, even when given the newly installed URL.
  NSURL *installedURL = [NSURL fileURLWithPath:nativeApp isDirectory:YES];
  NSString *bundleID = [NSBundle bundleWithURL:installedURL].bundleIdentifier;
  NSDate *installedAt = [NSFileManager.defaultManager attributesOfItemAtPath:native error:nil].fileModificationDate;
  if (bundleID.length && ![environment[@"CODEX_BRIDGE_REPLACES"] length]) {
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
      if (![app.bundleURL.URLByStandardizingPath isEqual:installedURL] ||
          (installedAt && [app.launchDate compare:installedAt] == NSOrderedAscending)) continue;
      if ([app activateWithOptions:NSApplicationActivateAllWindows]) return 0;
    }
  }
  configuration.createsNewApplicationInstance = YES;
  struct stat original;
  if (stat(executable, &original)) return 78;
  NSString *generation = NSUUID.UUID.UUIDString;
  launchEnvironment[@"CODEX_BRIDGE_DEV_INSTANCE"] = generation;
  NSString *previous = environment[@"CODEX_BRIDGE_REPLACES"];
  if (previous.length) launchEnvironment[@"CODEX_BRIDGE_REPLACES"] = previous;
  configuration.environment = launchEnvironment;
  configuration.activates = YES;
  __block BOOL done = NO;
  __block NSRunningApplication *client = nil;
  __block int status = 0;
  [NSWorkspace.sharedWorkspace openApplicationAtURL:installedURL
    configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
      if (error || !application) { status = 71; fprintf(stderr, "macOS could not open Codex Bridge (%ld).\n", (long)error.code); }
      client = application;
      done = YES;
    }];
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
  while (!done && deadline.timeIntervalSinceNow > 0) {
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
  }
  if (!done || status || !client) return done ? status : 75;
  return watchInstallation(client, outer, generation, original.st_ino);
 }
}
