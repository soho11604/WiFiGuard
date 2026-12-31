#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#import <arpa/inet.h>
#import <dlfcn.h>
#import <errno.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <notify.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <sys/ioctl.h>
#import <sys/socket.h>
#import <unistd.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#define WG_JBROOT_NS(path) jbroot(path)
#else
#import <rootless.h>
#define WG_JBROOT_NS(path) ROOT_PATH_NS(path)
#endif

// wifiguard-ctl v1.1.0 — Safe LAN privacy helper & lightweight background daemon
// for jailbroken iOS 15-16 (Dopamine RootHide & Rootless).
// - Runs automatically via postinst + LaunchDaemon (no terminal commands needed).
// - Responds live to Settings -> WiFiGuard switches via Darwin notifications.
// - Never modifies NVRAM (wifiaddr) or en0 MAC via ifconfig (bootloop-safe).

static NSString *WGBackupPath(void) {
    return WG_JBROOT_NS(@"/var/mobile/Library/Preferences/com.antigravity.wifiguard.backup.plist");
}

static NSDictionary *WGReadPrefs(void) {
    NSArray<NSString *> *paths = @[
        @"/var/mobile/Library/Preferences/com.antigravity.wifiguard.plist",
        WG_JBROOT_NS(@"/var/mobile/Library/Preferences/com.antigravity.wifiguard.plist"),
    ];
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    // Load jbroot first, then /var/mobile so standard PreferenceLoader writes win.
    for (NSString *path in [paths reverseObjectEnumerator]) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([d isKindOfClass:[NSDictionary class]]) {
            [merged addEntriesFromDictionary:d];
        }
    }
    return merged;
}

typedef const struct __SCPreferences *WGSCPreferencesRef;
typedef WGSCPreferencesRef (*SCPreferencesCreateFn)(CFAllocatorRef, CFStringRef, CFStringRef);
typedef Boolean (*SCPreferencesLockFn)(WGSCPreferencesRef, Boolean);
typedef Boolean (*SCPreferencesUnlockFn)(WGSCPreferencesRef);
typedef CFPropertyListRef (*SCPreferencesGetValueFn)(WGSCPreferencesRef, CFStringRef);
typedef Boolean (*SCPreferencesSetValueFn)(WGSCPreferencesRef, CFStringRef, CFPropertyListRef);
typedef Boolean (*SCPreferencesCommitChangesFn)(WGSCPreferencesRef);
typedef Boolean (*SCPreferencesApplyChangesFn)(WGSCPreferencesRef);
typedef Boolean (*SCPreferencesSetLocalHostNameFn)(WGSCPreferencesRef, CFStringRef);
typedef Boolean (*SCPreferencesSetComputerNameFn)(WGSCPreferencesRef, CFStringRef, CFStringEncoding);

typedef struct {
    void *handle;
    SCPreferencesCreateFn create;
    SCPreferencesLockFn lock;
    SCPreferencesUnlockFn unlock;
    SCPreferencesGetValueFn getValue;
    SCPreferencesSetValueFn setValue;
    SCPreferencesCommitChangesFn commit;
    SCPreferencesApplyChangesFn apply;
    SCPreferencesSetLocalHostNameFn setLocalHostName;
    SCPreferencesSetComputerNameFn setComputerName;
} WGSCAPI;

static BOOL WGLoadSCAPI(WGSCAPI *api) {
    memset(api, 0, sizeof(*api));
    api->handle = dlopen("/System/Library/Frameworks/SystemConfiguration.framework/SystemConfiguration", RTLD_NOW);
    if (!api->handle) {
        fprintf(stderr, "[-] Failed to open SystemConfiguration.framework: %s\n", dlerror());
        return NO;
    }
    api->create = (SCPreferencesCreateFn)dlsym(api->handle, "SCPreferencesCreate");
    api->lock = (SCPreferencesLockFn)dlsym(api->handle, "SCPreferencesLock");
    api->unlock = (SCPreferencesUnlockFn)dlsym(api->handle, "SCPreferencesUnlock");
    api->getValue = (SCPreferencesGetValueFn)dlsym(api->handle, "SCPreferencesGetValue");
    api->setValue = (SCPreferencesSetValueFn)dlsym(api->handle, "SCPreferencesSetValue");
    api->commit = (SCPreferencesCommitChangesFn)dlsym(api->handle, "SCPreferencesCommitChanges");
    api->apply = (SCPreferencesApplyChangesFn)dlsym(api->handle, "SCPreferencesApplyChanges");
    api->setLocalHostName = (SCPreferencesSetLocalHostNameFn)dlsym(api->handle, "SCPreferencesSetLocalHostName");
    api->setComputerName = (SCPreferencesSetComputerNameFn)dlsym(api->handle, "SCPreferencesSetComputerName");
    return (api->create && api->lock && api->unlock && api->getValue && api->setValue && api->commit && api->apply);
}

static NSDictionary *WGReadCurrentHostnames(WGSCAPI *api, WGSCPreferencesRef prefs) {
    NSDictionary *sysDict = (__bridge NSDictionary *)api->getValue(prefs, CFSTR("System"));
    NSString *localHostName = [sysDict[@"Network"][@"HostNames"][@"LocalHostName"] isKindOfClass:[NSString class]]
        ? sysDict[@"Network"][@"HostNames"][@"LocalHostName"] : @"";
    NSString *computerName = [sysDict[@"System"][@"ComputerName"] isKindOfClass:[NSString class]]
        ? sysDict[@"System"][@"ComputerName"] : @"";
    NSString *hostName = [sysDict[@"System"][@"HostName"] isKindOfClass:[NSString class]]
        ? sysDict[@"System"][@"HostName"] : @"";
    return @{
        @"LocalHostName": localHostName,
        @"ComputerName": computerName,
        @"HostName": hostName,
    };
}

static BOOL WGWriteHostnames(WGSCAPI *api, NSString *localHostName, NSString *computerName, NSString *hostName) {
    if (geteuid() != 0) {
        fprintf(stderr, "[-] Cần quyền root. Hãy chạy với sudo (vd: sudo wifiguard-ctl anonymize).\n");
        return NO;
    }

    WGSCPreferencesRef prefs = api->create(kCFAllocatorDefault, CFSTR("WiFiGuard"), NULL);
    if (!prefs) {
        fprintf(stderr, "[-] SCPreferencesCreate thất bại.\n");
        return NO;
    }

    if (!api->lock(prefs, true)) {
        fprintf(stderr, "[-] SCPreferencesLock thất bại (thiếu quyền root hoặc entitlement).\n");
        CFRelease(prefs);
        return NO;
    }

    BOOL ok = YES;

    if (api->setLocalHostName && localHostName.length > 0) {
        api->setLocalHostName(prefs, (__bridge CFStringRef)localHostName);
    }
    if (api->setComputerName && computerName.length > 0) {
        api->setComputerName(prefs, (__bridge CFStringRef)computerName, kCFStringEncodingUTF8);
    }

    // Update the System dictionary directly so both DHCP Option 12 and mDNS stay in sync.
    NSDictionary *existing = (__bridge NSDictionary *)api->getValue(prefs, CFSTR("System"));
    NSMutableDictionary *sysRoot = existing ? [existing mutableCopy] : [NSMutableDictionary dictionary];

    NSMutableDictionary *netDict = [sysRoot[@"Network"] isKindOfClass:[NSDictionary class]]
        ? [sysRoot[@"Network"] mutableCopy] : [NSMutableDictionary dictionary];
    NSMutableDictionary *hostNamesDict = [netDict[@"HostNames"] isKindOfClass:[NSDictionary class]]
        ? [netDict[@"HostNames"] mutableCopy] : [NSMutableDictionary dictionary];
    if (localHostName.length > 0) {
        hostNamesDict[@"LocalHostName"] = localHostName;
    }
    netDict[@"HostNames"] = hostNamesDict;
    sysRoot[@"Network"] = netDict;

    NSMutableDictionary *innerSys = [sysRoot[@"System"] isKindOfClass:[NSDictionary class]]
        ? [sysRoot[@"System"] mutableCopy] : [NSMutableDictionary dictionary];
    if (computerName.length > 0) {
        innerSys[@"ComputerName"] = computerName;
    }
    if (hostName.length > 0) {
        innerSys[@"HostName"] = hostName;
    } else if (localHostName.length > 0) {
        innerSys[@"HostName"] = localHostName;
    }
    sysRoot[@"System"] = innerSys;

    if (!api->setValue(prefs, CFSTR("System"), (__bridge CFPropertyListRef)sysRoot)) {
        fprintf(stderr, "[-] SCPreferencesSetValue thất bại.\n");
        ok = NO;
    }
    if (ok && !api->commit(prefs)) {
        fprintf(stderr, "[-] SCPreferencesCommitChanges thất bại.\n");
        ok = NO;
    }
    if (ok && !api->apply(prefs)) {
        fprintf(stderr, "[-] SCPreferencesApplyChanges thất bại.\n");
        ok = NO;
    }

    api->unlock(prefs);
    CFRelease(prefs);
    return ok;
}

static BOOL WGIsValidHostname(NSString *name) {
    if (name.length == 0 || name.length > 63) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"];
    return ([name rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound);
}

static NSString *WGGenerateNeutralHostname(void) {
    uint32_t rnd = arc4random_uniform(0xFFFF);
    return [NSString stringWithFormat:@"device-%04x", (unsigned int)rnd];
}

static void WGEnsureBackupSaved(WGSCAPI *api) {
    NSString *backupPath = WGBackupPath();
    if ([[NSFileManager defaultManager] fileExistsAtPath:backupPath]) {
        return;
    }
    NSString *parentDir = [backupPath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:parentDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    WGSCPreferencesRef prefs = api->create(kCFAllocatorDefault, CFSTR("WiFiGuard"), NULL);
    if (prefs) {
        NSDictionary *orig = WGReadCurrentHostnames(api, prefs);
        [orig writeToFile:backupPath atomically:YES];
        CFRelease(prefs);
    }
}

static int WGGetInterfaceUpState(const char *ifname) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return -1;
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, ifname, sizeof(ifr.ifr_name));
    int rc = ioctl(fd, SIOCGIFFLAGS, &ifr);
    close(fd);
    if (rc < 0) return -1;
    return (ifr.ifr_flags & IFF_UP) ? 1 : 0;
}

static int WGSetInterfaceUp(const char *ifname, BOOL bringUp) {
    if (geteuid() != 0) {
        fprintf(stderr, "[-] Cần quyền root (sudo) để thay đổi trạng thái giao diện %s.\n", ifname);
        return 1;
    }
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) {
        perror("socket");
        return 1;
    }
    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    strlcpy(ifr.ifr_name, ifname, sizeof(ifr.ifr_name));
    if (ioctl(fd, SIOCGIFFLAGS, &ifr) < 0) {
        fprintf(stderr, "[-] Không đọc được cờ giao diện %s: %s\n", ifname, strerror(errno));
        close(fd);
        return 1;
    }
    BOOL currentlyUp = (ifr.ifr_flags & IFF_UP) != 0;
    if (currentlyUp == bringUp) {
        close(fd);
        return 0;
    }
    if (bringUp) {
        ifr.ifr_flags |= IFF_UP;
    } else {
        ifr.ifr_flags &= ~IFF_UP;
    }
    if (ioctl(fd, SIOCSIFFLAGS, &ifr) < 0) {
        fprintf(stderr, "[-] Không cập nhật được giao diện %s: %s\n", ifname, strerror(errno));
        close(fd);
        return 1;
    }
    close(fd);
    return 0;
}

static BOOL WGRestoreOriginalHostname(WGSCAPI *api, BOOL quiet) {
    NSDictionary *backup = [NSDictionary dictionaryWithContentsOfFile:WGBackupPath()];
    if (!backup) {
        if (!quiet) fprintf(stderr, "[-] Chưa có bản sao lưu tên máy gốc.\n");
        return NO;
    }
    NSString *localName = [backup[@"LocalHostName"] isKindOfClass:[NSString class]] && [backup[@"LocalHostName"] length] > 0
        ? backup[@"LocalHostName"] : @"iPhone";
    NSString *compName = [backup[@"ComputerName"] isKindOfClass:[NSString class]] && [backup[@"ComputerName"] length] > 0
        ? backup[@"ComputerName"] : localName;
    NSString *hostName = [backup[@"HostName"] isKindOfClass:[NSString class]] && [backup[@"HostName"] length] > 0
        ? backup[@"HostName"] : localName;

    WGSCPreferencesRef prefs = api->create(kCFAllocatorDefault, CFSTR("WiFiGuard"), NULL);
    if (prefs) {
        NSDictionary *cur = WGReadCurrentHostnames(api, prefs);
        CFRelease(prefs);
        if ([cur[@"LocalHostName"] isEqualToString:localName] && [cur[@"ComputerName"] isEqualToString:compName]) {
            return YES;
        }
    }

    if (WGWriteHostnames(api, localName, compName, hostName)) {
        if (!quiet) printf("[+] Đã khôi phục tên gốc: %s (%s)\n", [localName UTF8String], [compName UTF8String]);
        return YES;
    }
    return NO;
}

static void WGSyncFromPrefs(WGSCAPI *api, BOOL quiet) {
    if (geteuid() != 0) {
        if (!quiet) fprintf(stderr, "[-] Cần quyền root để chạy sync.\n");
        return;
    }

    NSDictionary *prefs = WGReadPrefs();
    BOOL enabled = prefs[@"enabled"] ? [prefs[@"enabled"] boolValue] : YES;
    BOOL anonymizeLAN = prefs[@"anonymizeLAN"] ? [prefs[@"anonymizeLAN"] boolValue] : YES;
    BOOL quietAWDL = prefs[@"quietAWDL"] ? [prefs[@"quietAWDL"] boolValue] : YES;
    double rotateTs = [prefs[@"rotateTimestamp"] doubleValue];

    // 1. Sync LAN hostname anonymization (DHCP Option 12 + mDNS .local)
    WGSCPreferencesRef scPrefs = api->create(kCFAllocatorDefault, CFSTR("WiFiGuard"), NULL);
    NSString *curLocal = @"";
    if (scPrefs) {
        NSDictionary *cur = WGReadCurrentHostnames(api, scPrefs);
        curLocal = cur[@"LocalHostName"] ?: @"";
        CFRelease(scPrefs);
    }

    if (enabled && anonymizeLAN) {
        NSString *backupPath = WGBackupPath();
        NSMutableDictionary *meta = [NSMutableDictionary dictionaryWithContentsOfFile:backupPath];
        double lastAppliedRotate = [meta[@"LastRotateTimestamp"] doubleValue];
        BOOL needRotate = (rotateTs > 0.0 && rotateTs > lastAppliedRotate);
        BOOL alreadyAnon = [curLocal hasPrefix:@"device-"];

        if (!alreadyAnon || needRotate) {
            WGEnsureBackupSaved(api);
            NSString *nextName = WGGenerateNeutralHostname();
            if (WGWriteHostnames(api, nextName, nextName, nextName)) {
                if (!quiet) printf("[+] WiFiGuard sync: đổi tên LAN sang %s\n", [nextName UTF8String]);
                if (needRotate) {
                    NSMutableDictionary *updated = [NSMutableDictionary dictionaryWithContentsOfFile:backupPath] ?: [NSMutableDictionary dictionary];
                    updated[@"LastRotateTimestamp"] = @(rotateTs);
                    [updated writeToFile:backupPath atomically:YES];
                }
            }
        }
    } else if ([curLocal hasPrefix:@"device-"]) {
        WGRestoreOriginalHostname(api, quiet);
    }

    // 2. Sync AWDL quiet state
    int awdlState = WGGetInterfaceUpState("awdl0");
    if (enabled && quietAWDL) {
        if (awdlState == 1) {
            WGSetInterfaceUp("awdl0", NO);
            if (!quiet) printf("[+] WiFiGuard sync: đã tắt tạm awdl0\n");
        }
    } else {
        if (awdlState == 0) {
            WGSetInterfaceUp("awdl0", YES);
            if (!quiet) printf("[+] WiFiGuard sync: đã bật lại awdl0\n");
        }
    }
}

static void WGRunDaemon(WGSCAPI *api) {
    if (geteuid() != 0) {
        fprintf(stderr, "[-] Daemon cần chạy với quyền root.\n");
        exit(1);
    }

    WGSyncFromPrefs(api, YES);

    dispatch_queue_t q = dispatch_queue_create("com.antigravity.wifiguard.daemon", DISPATCH_QUEUE_SERIAL);

    int tokenSync = 0;
    notify_register_dispatch("com.antigravity.wifiguard/SyncDaemon", &tokenSync, q, ^(int token) {
        (void)token;
        @autoreleasepool {
            WGSyncFromPrefs(api, YES);
        }
    });

    int tokenReload = 0;
    notify_register_dispatch("com.antigravity.wifiguard/ReloadPrefs", &tokenReload, q, ^(int token) {
        (void)token;
        @autoreleasepool {
            WGSyncFromPrefs(api, YES);
        }
    });

    // Gentle 45-second watchdog: only checks awdl0 flag (single ioctl) if iOS resurrected it.
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC)),
                              (uint64_t)(45 * NSEC_PER_SEC),
                              (uint64_t)(5 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        @autoreleasepool {
            NSDictionary *prefs = WGReadPrefs();
            BOOL enabled = prefs[@"enabled"] ? [prefs[@"enabled"] boolValue] : YES;
            BOOL quietAWDL = prefs[@"quietAWDL"] ? [prefs[@"quietAWDL"] boolValue] : YES;
            if (enabled && quietAWDL && WGGetInterfaceUpState("awdl0") == 1) {
                WGSetInterfaceUp("awdl0", NO);
            }
        }
    });
    dispatch_resume(timer);

    dispatch_main();
}

static void WGPrintStatus(WGSCAPI *api) {
    WGSCPreferencesRef prefs = api->create(kCFAllocatorDefault, CFSTR("WiFiGuard"), NULL);
    if (prefs) {
        NSDictionary *names = WGReadCurrentHostnames(api, prefs);
        printf("=== WiFiGuard LAN Status ===\n");
        printf("LocalHostName  : %s\n", [(NSString *)names[@"LocalHostName"] UTF8String]);
        printf("ComputerName   : %s\n", [(NSString *)names[@"ComputerName"] UTF8String]);
        printf("HostName       : %s\n", [(NSString *)names[@"HostName"] UTF8String]);
        CFRelease(prefs);
    }

    struct ifaddrs *ifaddr = NULL;
    if (getifaddrs(&ifaddr) == 0) {
        for (struct ifaddrs *ifa = ifaddr; ifa != NULL; ifa = ifa->ifa_next) {
            if (!ifa->ifa_name) continue;
            if (strcmp(ifa->ifa_name, "en0") == 0 && ifa->ifa_addr && ifa->ifa_addr->sa_family == AF_INET) {
                char ip[INET_ADDRSTRLEN] = {0};
                struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
                inet_ntop(AF_INET, &sin->sin_addr, ip, sizeof(ip));
                printf("en0 IPv4       : %s\n", ip);
            }
            if (strcmp(ifa->ifa_name, "awdl0") == 0 && ifa->ifa_addr && ifa->ifa_addr->sa_family == AF_LINK) {
                printf("awdl0 state    : %s\n", (ifa->ifa_flags & IFF_UP) ? "UP (AirDrop/P2P active)" : "DOWN (quiet mode)");
            }
        }
        freeifaddrs(ifaddr);
    }

    BOOL hasBackup = [[NSFileManager defaultManager] fileExistsAtPath:WGBackupPath()];
    printf("Hostname Backup: %s\n", hasBackup ? "Saved (có thể chạy 'restore')" : "None");
}

static void WGPrintUsage(void) {
    printf("WiFiGuard CLI v1.1.0 (bootloop-safe LAN privacy helper)\n");
    printf("Cách dùng:\n");
    printf("  wifiguard-ctl status                 Xem tên LAN, IP en0 và trạng thái awdl0\n");
    printf("  sudo wifiguard-ctl sync              Áp dụng cấu hình từ Cài đặt -> WiFiGuard\n");
    printf("  sudo wifiguard-ctl anonymize [tên]   Ẩn danh LocalHostName/ComputerName (DHCP + mDNS)\n");
    printf("  sudo wifiguard-ctl restore           Khôi phục tên máy gốc đã sao lưu\n");
    printf("  sudo wifiguard-ctl quiet-awdl        Tắt tạm awdl0 (giảm lag nhảy kênh & ẩn P2P)\n");
    printf("  sudo wifiguard-ctl enable-awdl       Bật lại awdl0 (cho AirDrop/AirPlay)\n");
    printf("  sudo wifiguard-ctl daemon            Chạy dịch vụ nền tự đồng bộ theo Cài đặt\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            WGPrintUsage();
            return 0;
        }

        static WGSCAPI api;
        if (!WGLoadSCAPI(&api)) {
            return 1;
        }

        NSString *cmd = [NSString stringWithUTF8String:argv[1]];

        if ([cmd isEqualToString:@"status"]) {
            WGPrintStatus(&api);
            return 0;
        }

        if ([cmd isEqualToString:@"sync"]) {
            WGSyncFromPrefs(&api, NO);
            return 0;
        }

        if ([cmd isEqualToString:@"daemon"]) {
            WGRunDaemon(&api);
            return 0;
        }

        if ([cmd isEqualToString:@"anonymize"]) {
            NSString *target = (argc >= 3) ? [NSString stringWithUTF8String:argv[2]] : WGGenerateNeutralHostname();
            if (!WGIsValidHostname(target)) {
                fprintf(stderr, "[-] Tên không hợp lệ. Chỉ dùng chữ cái không dấu, số và dấu gạch ngang (tối đa 63 ký tự).\n");
                return 1;
            }

            WGEnsureBackupSaved(&api);

            if (WGWriteHostnames(&api, target, target, target)) {
                printf("[+] Đã đổi tên LAN (DHCP Option 12 + mDNS) sang: %s\n", [target UTF8String]);
                printf("[i] Hãy tắt rồi bật lại Wi-Fi để router cập nhật bảng DHCP mới.\n");
                return 0;
            }
            return 1;
        }

        if ([cmd isEqualToString:@"restore"]) {
            return WGRestoreOriginalHostname(&api, NO) ? 0 : 1;
        }

        if ([cmd isEqualToString:@"quiet-awdl"]) {
            if (WGSetInterfaceUp("awdl0", NO) == 0) {
                printf("[+] Đã tắt tạm awdl0 (giảm lag nhảy kênh Wi-Fi & hạn chế phát hiện P2P).\n");
                return 0;
            }
            return 1;
        }

        if ([cmd isEqualToString:@"enable-awdl"]) {
            if (WGSetInterfaceUp("awdl0", YES) == 0) {
                printf("[+] Đã bật lại awdl0.\n");
                return 0;
            }
            return 1;
        }

        WGPrintUsage();
        return 1;
    }
}
