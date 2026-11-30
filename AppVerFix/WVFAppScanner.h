//
//  WVFAppScanner.h
//  枚举设备上所有已安装 App，并提供版本字段探测
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 一个已安装 App 的描述
@interface WVFAppInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *bundlePath;      // /var/containers/.../Xxx.app
@property (nonatomic, copy) NSString *executable;      // 可执行文件名
@property (nonatomic, copy) NSString *shortVersion;    // CFBundleShortVersionString
@property (nonatomic, copy) NSString *bundleVersion;   // CFBundleVersion
@property (nonatomic, assign) BOOL isSystemApp;        // 在 /Applications 下
@property (nonatomic, strong) UIImage *icon;
@end

/// 扫描器
@interface WVFAppScanner : NSObject

/// 扫描所有 App（阻塞调用，建议放后台队列）
+ (NSArray<WVFAppInfo *> *)scanAllApps;

/// 读取指定 App 的 Info.plist 字典
+ (NSMutableDictionary *)infoDictAtPath:(NSString *)appPath;

/// 探测 Info.plist 里所有含 version 的键 -> 值
+ (NSDictionary<NSString *, id> *)versionKeysAtPath:(NSString *)appPath;

/// 探测二进制里所有 x.y.z 形式的版本字符串
+ (NSArray<NSString *> *)versionStringsInBinary:(NSString *)appPath;

@end
