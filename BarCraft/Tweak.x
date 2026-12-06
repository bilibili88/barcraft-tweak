// ============================================================================
// BarCraft 纯面板验证版
// 目的：只验证设置面板的图标 / 名称 / 页面能否显示
//
// 本版本：
//   - 不 hook 任何系统类
//   - 不初始化偏好、不注册通知、不启动任何后台任务
//   - 只在构造器写一条加载日志，用于确认 dylib 被注入
//   - 偏好面板 bundle 与 entry 独立安装，不依赖本 dylib
// ============================================================================

#import <Foundation/Foundation.h>
#import <time.h>
#import <unistd.h>

static void BCProbeLog(const char *stage) {
    const char *paths[] = {
        "/var/mobile/barcraft_probe.log",
        "/var/tmp/barcraft_probe.log"
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *file = fopen(paths[i], "a");
        if (!file) continue;
        time_t now = time(NULL);
        struct tm *local = localtime(&now);
        if (local) {
            fprintf(file, "[%02d:%02d:%02d] pid=%d %s\n",
                    local->tm_hour, local->tm_min, local->tm_sec, getpid(), stage);
        } else {
            fprintf(file, "pid=%d %s\n", getpid(), stage);
        }
        fclose(file);
        return;
    }
}

%ctor {
    BCProbeLog("panel-only:dylib-loaded (no hooks)");
}
