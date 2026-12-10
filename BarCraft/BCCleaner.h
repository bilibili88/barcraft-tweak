#import <Foundation/Foundation.h>

/// Install the NiceBarX-compatible background-app cleaner triggers.
/// The module reads cleanrecentlyapp, cleanrecentlyappinway and cleanappwhitelist
/// from com.research.barcraft.prefs.
void BCCleanerInstall(void);

/// Execute one background-app cleanup pass immediately.
void BCCleanNow(void);

/// Handle system://cleanprocess URL. Returns YES if consumed.
BOOL BCCleanerHandleURL(id url);

/// Trigger a cleanup pass from a status-bar pull-down gesture.
void BCCleanerHandleStatusBarPullDown(void);
