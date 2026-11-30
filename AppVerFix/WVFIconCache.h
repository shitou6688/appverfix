//
//  WVFIconCache.h
//  重建图标缓存（必须在 App 进程内执行，守护进程无效）
//

#import <Foundation/Foundation.h>

@interface WVFIconCache : NSObject

/// 完整重建：删 IconsCache → 重建 LS 数据库 → 重启桌面
/// @param completion 主线程回调
+ (void)rebuildWithLog:(void (^)(NSString *line))log
            completion:(void (^)(BOOL ok, NSString *msg))completion;

/// 只刷新指定 App（不重启桌面）
+ (BOOL)refreshApp:(NSString *)appPath;

@end
