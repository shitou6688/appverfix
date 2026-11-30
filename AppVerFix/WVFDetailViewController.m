//
//  WVFDetailViewController.m
//
//  流程：进入自动备份 → 改字段 → 应用改动 → 重建缓存 → 登录目标 App → 还原
//

#import "WVFDetailViewController.h"
#import "WVFPatcher.h"
#import "WVFIconCache.h"

#define CLR_BG      [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0]
#define CLR_CARD    [UIColor whiteColor]
#define CLR_TEXT    [UIColor colorWithRed:0.13 green:0.16 blue:0.20 alpha:1.0]
#define CLR_SUB     [UIColor colorWithRed:0.47 green:0.52 blue:0.57 alpha:1.0]
#define CLR_GREEN   [UIColor colorWithRed:0.07 green:0.72 blue:0.42 alpha:1.0]
#define CLR_BLUE    [UIColor colorWithRed:0.20 green:0.55 blue:0.90 alpha:1.0]
#define CLR_RED     [UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:1.0]
#define CLR_ORANGE  [UIColor colorWithRed:0.95 green:0.55 blue:0.13 alpha:1.0]
#define CLR_GRAY    [UIColor colorWithRed:0.52 green:0.57 blue:0.62 alpha:1.0]

@interface WVFDetailViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *applyBtn;
@property (nonatomic, strong) UIButton *rebuildBtn;
@property (nonatomic, strong) UIButton *restoreBtn;

@property (nonatomic, strong) NSArray<NSString *> *keys;
@property (nonatomic, strong) NSDictionary *originals;
@property (nonatomic, strong) NSMutableDictionary *edits;
@property (nonatomic, strong) NSString *backupName;
@property (nonatomic, assign) BOOL applied;
@end

@implementation WVFDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = CLR_BG;
    self.title = self.appInfo.displayName;
    self.edits = [NSMutableDictionary dictionary];

    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    if (h < 100) h = [UIScreen mainScreen].bounds.size.height;
    CGFloat safeTop = 20;
    CGFloat navH = 44;
    if (@available(iOS 11.0, *)) {
        safeTop = self.view.safeAreaInsets.top;
        navH = self.navigationController.navigationBar.frame.size.height;
    }
    CGFloat top = safeTop + navH;
    if (top < 64) top = 64;

    // ---- 底部按钮区（先布局，占住空间）----
    CGFloat btnH = 44;
    CGFloat gap = 8;
    CGFloat bottomPad = 12;
    CGFloat statusH = 30;
    CGFloat buttonsH = btnH * 3 + gap * 2 + statusH + bottomPad;

    CGFloat y = top;

    // ---- 头部信息卡 ----
    CGFloat headH = 88;
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, y, w, headH)];
    head.backgroundColor = CLR_CARD;
    [self.view addSubview:head];

    UILabel *bid = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, w - 32, 18)];
    bid.text = self.appInfo.bundleID;
    bid.font = [UIFont fontWithName:@"Menlo" size:12];
    bid.textColor = CLR_TEXT;
    [head addSubview:bid];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 30, w - 32, 16)];
    NSString *tag = self.appInfo.isSystemApp ? @"系统应用" : @"用户应用";
    sub.text = [NSString stringWithFormat:@"%@  ·  当前版本 %@",
                tag, self.appInfo.shortVersion.length ? self.appInfo.shortVersion : @"-"];
    sub.font = [UIFont systemFontOfSize:11.5];
    sub.textColor = CLR_SUB;
    [head addSubview:sub];

    UILabel *path = [[UILabel alloc] initWithFrame:CGRectMake(16, 50, w - 32, 30)];
    path.text = self.appInfo.bundlePath;
    path.font = [UIFont systemFontOfSize:10];
    path.textColor = CLR_SUB;
    path.numberOfLines = 2;
    [head addSubview:path];

    y += headH + 8;

    // ---- 表格 ----
    CGFloat tableH = h - y - buttonsH - 4;
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, y, w, tableH)
                                              style:UITableViewStyleGrouped];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.backgroundColor = CLR_BG;
    self.table.rowHeight = 56;
    [self.view addSubview:self.table];

    // ---- 底部按钮 ----
    CGFloat by = h - bottomPad - statusH - btnH * 3 - gap * 2;

    self.applyBtn = [self makeButton:@"① 应用改动" color:CLR_BLUE action:@selector(onApply)];
    self.applyBtn.frame = CGRectMake(16, by, w - 32, btnH);
    [self.view addSubview:self.applyBtn];
    by += btnH + gap;

    self.rebuildBtn = [self makeButton:@"② 重建图标缓存" color:CLR_ORANGE action:@selector(onRebuild)];
    self.rebuildBtn.frame = CGRectMake(16, by, w - 32, btnH);
    [self.view addSubview:self.rebuildBtn];
    by += btnH + gap;

    self.restoreBtn = [self makeButton:@"③ 还原到改前版本" color:CLR_GRAY action:@selector(onRestore)];
    self.restoreBtn.frame = CGRectMake(16, by, w - 32, btnH);
    self.restoreBtn.enabled = NO;
    self.restoreBtn.alpha = 0.5;
    [self.view addSubview:self.restoreBtn];
    by += btnH + 6;

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, by, w - 32, statusH)];
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.font = [UIFont systemFontOfSize:11.5];
    self.statusLabel.textColor = CLR_SUB;
    [self.view addSubview:self.statusLabel];

    [self loadInfo];
}

- (UIButton *)makeButton:(NSString *)title color:(UIColor *)color action:(SEL)sel
{
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    b.backgroundColor = color;
    b.layer.cornerRadius = 10;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)setStatus:(NSString *)text color:(UIColor *)color
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.statusLabel.textColor = color;
        self.statusLabel.text = text;
    });
}

#pragma mark - 加载 + 自动备份

- (void)loadInfo
{
    WVFAppInfo *a = self.appInfo;

    self.originals = [WVFAppScanner versionKeysAtPath:a.bundlePath];
    self.keys = [[self.originals allKeys] sortedArrayUsingSelector:@selector(compare:)];

    [self.table reloadData];

    // 自动备份
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *err = nil;
        NSString *name = [WVFPatcher backupInfoPlist:a.bundlePath error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (name) {
                self.backupName = name;
                [self setStatus:[NSString stringWithFormat:@"已自动备份：%@", name] color:CLR_SUB];
            } else {
                [self setStatus:[NSString stringWithFormat:@"备份失败：%@", err ?: @"未知"] color:CLR_RED];
            }
        });
    });
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return [NSString stringWithFormat:@"检测到 %lu 个版本字段（点击修改）",
            (unsigned long)self.keys.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"通常只改 CFBundleShortVersionString 和形如 XxxVersion 的构建号字段。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.keys.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *rid = @"k";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:rid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                     reuseIdentifier:rid];
        cell.backgroundColor = CLR_CARD;
    }

    NSString *k = self.keys[indexPath.row];
    id orig = self.originals[k];
    NSString *edited = self.edits[k];

    cell.textLabel.text = k;
    cell.textLabel.font = [UIFont systemFontOfSize:12];
    cell.textLabel.textColor = edited ? CLR_BLUE : CLR_TEXT;

    cell.detailTextLabel.font = [UIFont fontWithName:@"Menlo" size:13];
    if (edited) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  →  %@", orig, edited];
        cell.detailTextLabel.textColor = CLR_GREEN;
    } else {
        cell.detailTextLabel.text = [orig description];
        cell.detailTextLabel.textColor = CLR_SUB;
    }

    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSString *k = self.keys[indexPath.row];
    id orig = self.originals[k];

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:k
                         message:[NSString stringWithFormat:@"当前值：%@\n输入新版本号", orig]
                  preferredStyle:UIAlertControllerStyleAlert];

    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [orig description];
        tf.placeholder = @"如 8.0.99";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.font = [UIFont fontWithName:@"Menlo" size:14];
    }];

    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (self.edits[k]) {
        [ac addAction:[UIAlertAction actionWithTitle:@"撤销修改"
                                               style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *x) {
            [ws.edits removeObjectForKey:k];
            [ws.table reloadData];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"确定"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) {
        NSString *v = [ac.textFields.firstObject.text
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!v.length) return;
        if ([v isEqual:[orig description]]) {
            [ws.edits removeObjectForKey:k];
        } else {
            ws.edits[k] = v;
        }
        [ws.table reloadData];
    }]];

    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - ① 应用改动

- (void)onApply
{
    if (!self.edits.count) {
        [self setStatus:@"还没有改动，先点上面某个字段修改" color:CLR_ORANGE];
        return;
    }
    if (!self.backupName) {
        [self setStatus:@"备份还没完成，请稍等" color:CLR_ORANGE];
        return;
    }

    self.applyBtn.enabled = NO;
    [self setStatus:@"正在写入…" color:CLR_SUB];

    WVFAppInfo *a = self.appInfo;
    NSDictionary *changes = [self.edits copy];

    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *err = nil;
        BOOL ok = [WVFPatcher applyInfoChanges:changes toApp:a.bundlePath error:&err];

        dispatch_async(dispatch_get_main_queue(), ^{
            ws.applyBtn.enabled = YES;
            if (ok) {
                ws.applied = YES;
                ws.restoreBtn.enabled = YES;
                ws.restoreBtn.alpha = 1.0;
                [ws setStatus:[NSString stringWithFormat:@"✓ 已写入 %lu 个字段，下一步点「重建图标缓存」",
                               (unsigned long)changes.count]
                        color:CLR_GREEN];
            } else {
                [ws setStatus:[NSString stringWithFormat:@"✗ 写入失败：%@", err ?: @"未知"]
                        color:CLR_RED];
            }
        });
    });
}

#pragma mark - ② 重建缓存

- (void)onRebuild
{
    self.rebuildBtn.enabled = NO;
    [self setStatus:@"重建中…" color:CLR_ORANGE];

    __weak typeof(self) ws = self;
    [WVFIconCache rebuildWithLog:^(NSString *line) {
        NSLog(@"[AppVerFix] %@", line);
    } completion:^(BOOL ok, NSString *msg) {
        ws.rebuildBtn.enabled = YES;
        [ws setStatus:[NSString stringWithFormat:@"%@ · 黑屏后从后台重新打开 %@",
                       msg, ws.appInfo.displayName]
                color:(ok ? CLR_GREEN : CLR_RED)];
        if (ok) {
            dispatch_async(dispatch_get_main_queue(), ^{
                ws.restoreBtn.enabled = YES;
                ws.restoreBtn.alpha = 1.0;
            });
        }
    }];
}

#pragma mark - ③ 还原

- (void)onRestore
{
    if (!self.backupName) {
        [self setStatus:@"没有可用的备份" color:CLR_RED];
        return;
    }

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:@"还原到改前版本"
                         message:[NSString stringWithFormat:
                                  @"将用备份 %@ 覆盖 Info.plist，之后需要再次重建图标缓存。",
                                  self.backupName]
                  preferredStyle:UIAlertControllerStyleAlert];

    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定还原"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *x) {
        ws.restoreBtn.enabled = NO;
        [ws setStatus:@"正在还原…" color:CLR_SUB];

        WVFAppInfo *a = ws.appInfo;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            NSString *err = nil;
            BOOL ok = [WVFPatcher restoreBackup:ws.backupName toApp:a.bundlePath error:&err];

            dispatch_async(dispatch_get_main_queue(), ^{
                ws.restoreBtn.enabled = YES;
                if (ok) {
                    ws.applied = NO;
                    [ws.edits removeAllObjects];
                    [ws.table reloadData];
                    [ws setStatus:@"✓ 已还原，请再点一次「重建图标缓存」" color:CLR_GREEN];
                } else {
                    [ws setStatus:[NSString stringWithFormat:@"✗ 还原失败：%@", err ?: @"未知"]
                            color:CLR_RED];
                }
            });
        });
    }]];

    [self presentViewController:ac animated:YES completion:nil];
}

@end
