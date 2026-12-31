#import "WGPRootListController.h"
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <spawn.h>
#import <sys/wait.h>
#import <unistd.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#define WG_JBROOT_C(path) jbroot(path)
#else
#import <rootless.h>
#define WG_JBROOT_C(path) ROOT_PATH(path)
#endif

@implementation WGPRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)rotateLanName {
    double now = [[NSDate date] timeIntervalSince1970];
    CFStringRef domain = CFSTR("com.antigravity.wifiguard");
    CFPreferencesSetAppValue(CFSTR("anonymizeLAN"), kCFBooleanTrue, domain);
    CFPreferencesSetAppValue(CFSTR("rotateTimestamp"), (__bridge CFNumberRef)@(now), domain);
    CFPreferencesAppSynchronize(domain);

    notify_post("com.antigravity.wifiguard/SyncDaemon");

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"WiFiGuard"
                         message:@"Đã gửi lệnh tạo tên LAN ngẫu nhiên mới (device-XXXX). Hãy tắt rồi bật lại Wi-Fi để router và mạng LAN cập nhật tên mới."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)respringDevice {
    pid_t pid = 0;
    const char *sbreloadPath = WG_JBROOT_C("/usr/bin/sbreload");
    if (sbreloadPath && access(sbreloadPath, X_OK) == 0) {
        const char *args[] = { "sbreload", NULL };
        if (posix_spawn(&pid, sbreloadPath, NULL, NULL, (char *const *)args, NULL) == 0) {
            int status = 0;
            waitpid(pid, &status, 0);
            return;
        }
    }

    const char *killallPath = WG_JBROOT_C("/usr/bin/killall");
    if (!killallPath || access(killallPath, X_OK) != 0) {
        killallPath = "/usr/bin/killall";
    }
    const char *args[] = { "killall", "-9", "SpringBoard", NULL };
    if (posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)args, NULL) == 0) {
        int status = 0;
        waitpid(pid, &status, 0);
    }
}

@end
