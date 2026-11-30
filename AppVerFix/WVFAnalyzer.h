//
//  WVFAnalyzer.h
//  智能分析：判断哪个字段是"显示版本"，哪个是"上报版本"
//

#import <Foundation/Foundation.h>
#import "WVFAppScanner.h"

typedef NS_ENUM(NSInteger, WVFFieldRole) {
    WVFFieldRoleIgnore = 0,      // 不动（CFBundleInfoDictionaryVersion / DTPlatformVersion 等）
    WVFFieldRoleDisplay,         // 显示版本（CFBundleShortVersionString）
    WVFFieldRoleReport,          // 上报版本（自定义键，如 WeChatBundleVersion）
    WVFFieldRoleBuild,           // 构建号（CFBundleVersion，通常不动）
    WVFFieldRoleMinOS,           // 最低系统要求（绝对不动）
};

@interface WVFAnalysis : NSObject
@property (nonatomic, copy) NSString *displayKey;        // 显示版本键名
@property (nonatomic, copy) NSString *reportKey;         // 上报版本键名（可能为 nil）
@property (nonatomic, copy) NSString *displayValue;      // 当前值
@property (nonatomic, copy) NSString *reportValue;       // 当前值
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *roles;  // 键 -> WVFFieldRole
@property (nonatomic, copy) NSString *hint;              // 给用户看的说明
@property (nonatomic, assign) BOOL canPatch;             // 是否可改
@end

@interface WVFAnalyzer : NSObject

/// 分析指定 App 的版本字段
+ (WVFAnalysis *)analyze:(NSString *)appPath;

/// 把版本号最后一段升到指定值（如 8.0.65 -> 8.0.99）
+ (NSString *)bumpTo:(NSString *)version lastPart:(NSString *)lastPart;

/// 生成一个推荐的新版本（比当前大）
+ (NSString *)recommendFor:(NSString *)current;

/// 比较版本号 a >= b
+ (BOOL)versionAtLeast:(NSString *)a than:(NSString *)b;

@end
