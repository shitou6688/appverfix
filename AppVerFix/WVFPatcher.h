//
//  WVFPatcher.h
//  版本字段改写：Info.plist + 二进制等长替换
//

#import <Foundation/Foundation.h>

@interface WVFPatcher : NSObject

/// 备份 App 的 Info.plist 到沙盒工作目录，返回备份文件名
+ (NSString *)backupInfoPlist:(NSString *)appPath error:(NSString **)err;

/// 改写 Info.plist 中的指定键（只改传入的键，其余不动）
/// @param changes 键 -> 新值（NSString 或 NSNumber）
/// @return 是否成功
+ (BOOL)applyInfoChanges:(NSDictionary<NSString *, id> *)changes
                 toApp:(NSString *)appPath
                 error:(NSString **)err;

/// 在二进制里做等长字符串替换（例如 "8.0.65" -> "8.0.99"）
/// 长度必须一致，否则跳过
+ (BOOL)replaceInBinary:(NSString *)appPath
                 oldStr:(NSString *)oldStr
                 newStr:(NSString *)newStr
                  error:(NSString **)err;

/// 诊断：描述文件属主 / 权限 / 可写性
+ (NSString *)describePath:(NSString *)path;

/// 查指定 App 的最新备份
+ (NSString *)latestBackupForApp:(NSString *)appPath;

/// 当前 Info.plist 是否与备份一致（用于判断是否需要还原）
+ (BOOL)appInfoMatchesBackup:(NSString *)backupName forApp:(NSString *)appPath;

/// 列出备份
+ (NSArray<NSString *> *)backupList;

/// 从备份还原
+ (BOOL)restoreBackup:(NSString *)backupName
                toApp:(NSString *)appPath
                error:(NSString **)err;

@end
