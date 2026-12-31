#import "WGPRootListController.h"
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
