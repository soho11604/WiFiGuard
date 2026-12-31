#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#define WG_JBROOT_NS(path) jbroot(path)
#else
#import <rootless.h>
#define WG_JBROOT_NS(path) ROOT_PATH_NS(path)
#endif

// WiFiGuard — Bootloop-safe Wi-Fi stability & RSSI scan enhancement tweak.
// Injects ONLY into SpringBoard and Preferences (never into wifid/configd)
// and resolves MobileWiFi.framework dynamically via dlopen/dlsym so Linux Theos
// builds need no private .tbd stubs and missing symbols degrade safely.

static NSString *const kWGPrefsDomain = @"com.antigravity.wifiguard";
static NSString *const kWGPrefsChangedNotification = @"com.antigravity.wifiguard/ReloadPrefs";

static BOOL gEnabled = YES;
static BOOL gKeepWiFiAlive = YES;
static BOOL gRemoveRSSILimit = YES;

#pragma mark - MobileWiFi Dynamic Loader

typedef struct __WiFiManager *WGWiFiManagerRef;
typedef WGWiFiManagerRef (*WGWiFiManagerClientCreateFn)(CFAllocatorRef allocator, int flags);
typedef void (*WGWiFiManagerClientScheduleWithRunLoopFn)(WGWiFiManagerRef manager, CFRunLoopRef runLoop, CFStringRef mode);
typedef void (*WGWiFiManagerClientUnscheduleFromRunLoopFn)(WGWiFiManagerRef manager);
typedef void (*WGWiFiManagerClientSetPropertyFn)(WGWiFiManagerRef manager, CFStringRef property, CFPropertyListRef value);
typedef void (*WGWiFiManagerClientSetTypeFn)(WGWiFiManagerRef manager, int type);

static void *gMobileWiFiHandle = NULL;
static WGWiFiManagerRef gWiFiManager = NULL;
static BOOL gWiFiManagerScheduled = NO;

static WGWiFiManagerClientCreateFn pWiFiManagerClientCreate = NULL;
static WGWiFiManagerClientScheduleWithRunLoopFn pWiFiManagerClientScheduleWithRunLoop = NULL;
static WGWiFiManagerClientUnscheduleFromRunLoopFn pWiFiManagerClientUnscheduleFromRunLoop = NULL;
static WGWiFiManagerClientSetPropertyFn pWiFiManagerClientSetProperty = NULL;
static WGWiFiManagerClientSetTypeFn pWiFiManagerClientSetType = NULL;
static CFStringRef gEnhancedWoWKey = NULL;

static BOOL WGLoadMobileWiFi(void) {
    if (gMobileWiFiHandle) {
        return (pWiFiManagerClientCreate != NULL);
    }

    // Apple system private frameworks stay in the OS shared cache on both rootfull and rootless.
    gMobileWiFiHandle = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
    if (!gMobileWiFiHandle) {
        NSLog(@"[WiFiGuard] MobileWiFi.framework could not be opened: %s", dlerror());
        return NO;
    }

    pWiFiManagerClientCreate = (WGWiFiManagerClientCreateFn)dlsym(gMobileWiFiHandle, "WiFiManagerClientCreate");
    pWiFiManagerClientScheduleWithRunLoop = (WGWiFiManagerClientScheduleWithRunLoopFn)dlsym(gMobileWiFiHandle, "WiFiManagerClientScheduleWithRunLoop");
    pWiFiManagerClientUnscheduleFromRunLoop = (WGWiFiManagerClientUnscheduleFromRunLoopFn)dlsym(gMobileWiFiHandle, "WiFiManagerClientUnscheduleFromRunLoop");
    pWiFiManagerClientSetProperty = (WGWiFiManagerClientSetPropertyFn)dlsym(gMobileWiFiHandle, "WiFiManagerClientSetProperty");
    pWiFiManagerClientSetType = (WGWiFiManagerClientSetTypeFn)dlsym(gMobileWiFiHandle, "WiFiManagerClientSetType");

    CFStringRef *wowSym = (CFStringRef *)dlsym(gMobileWiFiHandle, "kWiFiPreferenceEnhancedWoWEnabledKey");
    if (wowSym && *wowSym) {
        gEnhancedWoWKey = *wowSym;
    } else {
        gEnhancedWoWKey = CFSTR("EnhancedWoWEnabled");
    }

    return (pWiFiManagerClientCreate != NULL);
}

static void WGApplyKeepAliveState(void) {
    if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
        return;
    }

    BOOL shouldKeepAlive = (gEnabled && gKeepWiFiAlive);
    if (!WGLoadMobileWiFi()) {
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (shouldKeepAlive) {
            if (!gWiFiManager && pWiFiManagerClientCreate) {
                gWiFiManager = pWiFiManagerClientCreate(kCFAllocatorDefault, 0);
            }
            if (!gWiFiManager) {
                NSLog(@"[WiFiGuard] WiFiManagerClientCreate returned NULL.");
                return;
            }
            if (pWiFiManagerClientSetType) {
                // Type 1 = persistent background client (avoids aggressive sleep teardown).
                pWiFiManagerClientSetType(gWiFiManager, 1);
            }
            if (pWiFiManagerClientSetProperty && gEnhancedWoWKey) {
                pWiFiManagerClientSetProperty(gWiFiManager, gEnhancedWoWKey, kCFBooleanTrue);
            }
            if (!gWiFiManagerScheduled && pWiFiManagerClientScheduleWithRunLoop) {
                pWiFiManagerClientScheduleWithRunLoop(gWiFiManager, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
                gWiFiManagerScheduled = YES;
            }
            NSLog(@"[WiFiGuard] Wi-Fi keep-alive assertion active in SpringBoard.");
        } else if (gWiFiManager) {
            if (pWiFiManagerClientSetType) {
                pWiFiManagerClientSetType(gWiFiManager, 0);
            }
            if (gWiFiManagerScheduled && pWiFiManagerClientUnscheduleFromRunLoop) {
                pWiFiManagerClientUnscheduleFromRunLoop(gWiFiManager);
                gWiFiManagerScheduled = NO;
            }
            CFRelease(gWiFiManager);
            gWiFiManager = NULL;
            NSLog(@"[WiFiGuard] Wi-Fi keep-alive assertion released.");
        }
    });
}

#pragma mark - Preferences Loader (Rootless + Rootfull)

static NSDictionary *WGReadPrefsDictionary(void) {
    NSArray<NSString *> *paths = @[
        WG_JBROOT_NS(@"/var/mobile/Library/Preferences/com.antigravity.wifiguard.plist"),
        @"/var/mobile/Library/Preferences/com.antigravity.wifiguard.plist",
    ];
    for (NSString *path in paths) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
        if (dict) {
            return dict;
        }
    }
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kWGPrefsDomain];
    return [defaults dictionaryRepresentation];
}

static void WGReloadPrefs(void) {
    NSDictionary *prefs = WGReadPrefsDictionary();
    gEnabled = prefs[@"enabled"] ? [prefs[@"enabled"] boolValue] : YES;
    gKeepWiFiAlive = prefs[@"keepWiFiAlive"] ? [prefs[@"keepWiFiAlive"] boolValue] : YES;
    gRemoveRSSILimit = prefs[@"removeRSSILimit"] ? [prefs[@"removeRSSILimit"] boolValue] : YES;
    WGApplyKeepAliveState();
}

static void WGPrefsChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    WGReloadPrefs();
}

#pragma mark - WiFiKit Scan Threshold Hook (Preferences)

%group WiFiScanHooks

%hook WFScanRequest

- (BOOL)applyRssiThresholdFilter {
    if (gEnabled && gRemoveRSSILimit) {
        return NO;
    }
    return %orig;
}

%end

%end

#pragma mark - SpringBoard Wake Hook

%group SpringBoardHooks

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    WGApplyKeepAliveState();
}

%end

%end

#pragma mark - Constructor

static BOOL gScanHooksInitialized = NO;

static void WGInitWiFiScanHooksIfReady(void) {
    if (!gScanHooksInitialized && NSClassFromString(@"WFScanRequest")) {
        gScanHooksInitialized = YES;
        %init(WiFiScanHooks);
    }
}

%ctor {
    @autoreleasepool {
        WGReloadPrefs();

        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            NULL,
            WGPrefsChangedCallback,
            (__bridge CFStringRef)kWGPrefsChangedNotification,
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );

        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if ([bundleID isEqualToString:@"com.apple.springboard"]) {
            %init(SpringBoardHooks);
            WGApplyKeepAliveState();
        } else if ([bundleID isEqualToString:@"com.apple.Preferences"]) {
            // WiFiKit is loaded lazily when entering Settings -> Wi-Fi.
            WGInitWiFiScanHooksIfReady();
            if (!gScanHooksInitialized) {
                __block id observer = nil;
                observer = [[NSNotificationCenter defaultCenter]
                    addObserverForName:NSBundleDidLoadNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification *note) {
                                WGInitWiFiScanHooksIfReady();
                                if (gScanHooksInitialized && observer) {
                                    [[NSNotificationCenter defaultCenter] removeObserver:observer];
                                    observer = nil;
                                }
                            }];
            }
        }
    }
}
