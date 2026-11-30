//
//  WVFDetailViewController.m
//
//  展示探测到的版本字段，允许逐项修改，并支持：
//    · 备份
//    · 应用改动
//    · 还原备份
//

#import "WVFDetailViewController.h"
#import "WVFPatcher.h"

#define CLR_BG      [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0]
#define CLR_CARD    [UIColor whiteColor]
#define CLR_TEXT    [UIColor colorWithRed:0.13 green:0.16 blue:0.20 alpha:1.0]
#define CLR_SUB     [UIColor colorWithRed:0.47 green:0.52 blue:0.57 alpha:1.0]
#define CLR_GREEN   [UIColor colorWithRed:0.07 green:0.72 blue:0.42 alpha:1.0]
#define CLR_BLUE    [UIColor colorWithRed:0.20 green:0.55 blue:0.90 alpha:1.0]
#define CLR_RED     [UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:1.0]
#define CLR_ORANGE  [UIColor colorWithRed:0.95 green:0.55 blue:0.13 alpha:1.0]

@interface WVFDetailViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UILabel *header;
@property (nonatomic, strong) UILabel *status;

@property (nonatomic, strong) NSArray<NSString *> *plistKeys;      // 探测到的键名
@property (nonatomic, strong) NSDictionary *plistValues;           // 键 -> 原始值
@property (nonatomic, strong) NSMutableDictionary *edits;          // 键 -> 新值（用户改的）
@property (nonatomic, strong) NSArray<NSString *> *binVersions;    // 二进制里的版本串
@property (nonatomic, strong) NSString *backupName;                // 本次备份文件名
@end

@implementation WVFDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = CLR_BG;
    self.title = self.appInfo.displayName;
    self.edits = [NSMutableDictionary dictionary];

    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    // 头部信息
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 88, w, 96)];
    head.backgroundColor = CLR_CARD;
    [self.view addSubview:head];

    self.header = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, w - 32, 76)];
    self.header.numberOfLines = 0;
    self.header.font = [UIFont systemFontOfSize:11.5];
    self.header.textColor = CLR_SUB;
    [head addSubview:self.header];

    // 列表
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, 184, w, h - 184 - 120)
                                              style:UITableViewStyleGrouped];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.backgroundColor = CLR_BG;
    [self.view addSubview:self.table];

    // 底部状态
    self.status = [[UILabel alloc] initWithFrame:CGRectMake(16, h - 116, w - 32, 40)];
    self.status.numberOfLines = 2;
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.font = [UIFont systemFontOfSize:11.5];
    self.status.textColor = CLR_SUB;
    self.status.text = @"";
    [self.view addSubview:self.status];

    // 应用按钮
    UIButton *apply = [UIButton buttonWithType:UIButtonTypeCustom];
    apply.frame = CGRectMake(16, h - 72, w - 32, 44);
    [apply setTitle:@"应用改动" forState:UIControlStateNormal];
    [apply setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    apply.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    apply.backgroundColor = CLR_GREEN;
    apply.layer.cornerRadius = 10;
    [apply addTarget:self action:@selector(onApply) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:apply];

    [self reloadInfo];
}

- (void)reloadInfo
{
    WVFAppInfo *a = self.appInfo;

    self.plistValues = [WVFAppScanner versionKeysAtPath:a.bundlePath];
    self.plistKeys = [[self.plistValues allKeys] sortedArrayUsingSelector:@selector(compare:)];
    self.binVersions = [WVFAppScanner versionStringsInBinary:a.bundlePath];

    self.header.text = [NSString stringWithFormat:
        @"%@\n%@\n路径：%@",
        a.bundleID,
        a.isSystemApp ? @"系统应用" : @"用户应用",
        a.bundlePath];

    // 自动备份一次
    if (!self.backupName) {
        NSString *err = nil;
        self.backupName = [WVFPatcher backupInfoPlist:a.bundlePath error:&err];
        if (self.backupName) {
            self.status.textColor = CLR_SUB;
            self.status.text = [NSString stringWithFormat:@"已自动备份：%@", self.backupName];
        } else {
            self.status.textColor = CLR_RED;
            self.status.text = [NSString stringWithFormat:@"备份失败：%@", err ?: @"未知"];
        }
    }

    [self.table reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) {
        return [NSString stringWithFormat:@"Info.plist 版本字段（%lu 个，点击修改）",
                (unsigned long)self.plistKeys.count];
    }
    return [NSString stringWithFormat:@"二进制中的版本串（%lu 个，仅供参考）",
            (unsigned long)self.binVersions.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0) {
        return @"点某项可修改。灰色表示不修改。CFBundleVersion / CFBundleInfoDictionaryVersion 等通常不需要改。";
    }
    return @"这些字符串在程序里，改 plist 无效时需要在这里做等长替换。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return self.plistKeys.count;
    return self.binVersions.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *rid = @"d";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:rid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                     reuseIdentifier:rid];
        cell.backgroundColor = CLR_CARD;
        cell.textLabel.font = [UIFont systemFontOfSize:12];
        cell.detailTextLabel.font = [UIFont fontWithName:@"Menlo" size:13];
    }

    if (indexPath.section == 0) {
        NSString *k = self.plistKeys[indexPath.row];
        id orig = self.plistValues[k];
        NSString *edited = self.edits[k];

        cell.textLabel.text = k;
        cell.textLabel.textColor = edited ? CLR_BLUE : CLR_TEXT;

        if (edited) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  →  %@", orig, edited];
            cell.detailTextLabel.textColor = CLR_GREEN;
        } else {
            cell.detailTextLabel.text = [orig description];
            cell.detailTextLabel.textColor = CLR_SUB;
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"二进制字符串";
        cell.textLabel.textColor = CLR_SUB;
        cell.detailTextLabel.text = self.binVersions[indexPath.row];
        cell.detailTextLabel.textColor = CLR_TEXT;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 0) return;

    NSString *k = self.plistKeys[indexPath.row];
    id orig = self.plistValues[k];

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:k
                         message:[NSString stringWithFormat:@"当前值：%@", orig]
                  preferredStyle:UIAlertControllerStyleAlert];

    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [orig description];
        tf.placeholder = @"新版本号，如 8.0.99";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];

    __weak typeof(self) weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"清除修改"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *x) {
        [weakSelf.edits removeObjectForKey:k];
        [weakSelf.table reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) {
        NSString *v = [ac.textFields.firstObject.text
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!v.length) return;
        weakSelf.edits[k] = v;
        [weakSelf.table reloadData];
    }]];

    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 应用

- (void)onApply
{
    if (!self.edits.count) {
        self.status.textColor = CLR_ORANGE;
        self.status.text = @"还没有任何改动，先点上面某个字段修改";
        return;
    }

    self.status.textColor = CLR_SUB;
    self.status.text = @"正在写入…";

    WVFAppInfo *a = self.appInfo;
    NSDictionary *changes = [self.edits copy];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *err = nil;
        BOOL ok = [WVFPatcher applyInfoChanges:changes toApp:a.bundlePath error:&err];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                weakSelf.status.textColor = CLR_GREEN;
                weakSelf.status.text = [NSString stringWithFormat:
                    @"✓ 已写入 %lu 个字段。改完请重建图标缓存或重启目标 App。",
                    (unsigned long)changes.count];
            } else {
                weakSelf.status.textColor = CLR_RED;
                weakSelf.status.text = [NSString stringWithFormat:@"✗ 写入失败：%@", err ?: @"未知"];
            }
        });
    });
}

@end
