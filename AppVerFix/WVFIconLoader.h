//
//  WVFIconLoader.h
//  从 .app 里提取真实图标
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

@interface WVFIconLoader : NSObject

/// 读取指定 App 的图标（失败返回 nil）
/// 依次尝试：
///   1. Info.plist 里 CFBundleIcons 声明的文件名
///   2. Assets.car 里的 AppIcon（需要私有 API）
///   3. 目录下所有 AppIcon*.png，取最大的
///   4. iTunesArtwork
+ (UIImage *)iconForAppPath:(NSString *)appPath;

/// 快速版：只用 plist 声明 + 目录 png，不碰 Assets.car（可任意线程）
+ (UIImage *)quickIconForAppPath:(NSString *)appPath;

@end
