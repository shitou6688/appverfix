//
//  WVFDetailViewController.m
//
//  上中下三框布局（与微版助手一致）：
//    ┌─────────────────────────┐
//    │ 上框：当前版本 → 目标版本  │  两列输入 + 三个按钮 + 结果条
//    ├─────────────────────────┤
//    │ 中框：运行日志            │
//    ├─────────────────────────┤
//    │ 下框：使用教程            │
//    └─────────────────────────┘
//

#import "WVFDetailViewController.h"
#import "WVFPatcher.h"
#import "WVFIconCache.h"
#import "WVFAnalyzer.h"

#define CLR_BG      [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0]
#define CLR_CARD    [UIColor whiteColor]
#define CLR_TEXT    [UIColor colorWithRed:0.13 green:0.16 blue:0.20 alpha:1.0]
#define CLR_SUB     [UIColor colorWithRed:0.47 green:0.52 blue:0.57 alpha:1.0]
#define CLR_GREEN   [UIColor colorWithRed:0.07 green:0.72 blue:0.42 alpha:1.0]
#define CLR_BLUE    [UIColor colorWithRed:0.20 green:0.55 blue:0.90 alpha:1.0]
#define CLR_RED     [UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:1.0]
#define CLR_ORANGE  [UIColor colorWithRed:0.95 green:0.55 blue:0.13 alpha:1.0]
#define CLR_GRAY    [UIColor colorWithRed:0.52 green:0.57 blue:0.62 alpha:1.0]

@interface WVFDetailViewController ()
@property (nonatomic, strong) WVFAnalysis *analysis;
@property (nonatomic, strong) NSString *backupName;

// 上框
@property (nonatomic, strong) UIView *topBox;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *curLabel;
@property (nonatomic, strong) UITextField *displayField;
@property (nonatomic, strong) UITextField *reportField;
@property (nonatomic, strong) UILabel *displayCaption;
@property (nonatomic, strong) UILabel *reportCaption;
@property (nonatomic, strong) UIButton *patchBtn;
@property (nonatomic, strong) UIButton *rebuildBtn;
@property (nonatomic, strong) UIButton *restoreBtn;
@property (nonatomic, strong) UILabel *resultBanner;

// 中框
@property (nonatomic, strong) UIView *midBox;
@property (nonatomic, strong) UITextView *logView;

// 下框
@property (nonatomic, strong) UIView *botBox;
@property (nonatomic, strong) UITextView *tutorialView;

@property (nonatomic, strong) NSMutableArray<NSString *> *logs;
@end

@implementation WVFDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = CLR_BG;
    self.title = self.appInfo.displayName;
    self.logs = [NSMutableArray array];

    // 关键：不要让内容延伸到导航栏 / 标签栏下方
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.extendedLayoutIncludesOpaqueBars = NO;
    self.automaticallyAdjustsScrollViewInsets = NO;

    [self buildUI];
    [self loadAnalysis];
}

#pragma mark - UI

- (void)buildUI
{
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    // edgesForExtendedLayout = None 时，view 的 (0,0) 已经在导航栏下方，
    // 所以 top 直接用 0，只预留一点内边距。
    CGFloat top = 8;
    CGFloat botInset = 8;
    if (@available(iOS 11.0, *)) {
        CGFloat b = self.view.safeAreaInsets.bottom;
        if (b > 0) botInset = b;
    }

    CGFloat pad = 12;
    CGFloat gap = 10;
    CGFloat availH = h - top - botInset - 12;

    // 上框：固定高度（内容固定）
    CGFloat topH = 232;
    // 中框（日志）：小一点
    CGFloat midH = availH * 0.24;
    if (midH < 100) midH = 100;
    if (midH > 150) midH = 150;
    // 下框（教程）：吃掉剩余空间，保证教程完整显示
    CGFloat botH = availH - topH - midH - gap * 2;
    if (botH < 150) {
        // 空间实在不够，优先缩日志
        midH = MAX(80, availH - topH - 150 - gap * 2);
        botH = availH - topH - midH - gap * 2;
    }

    // ---------- 上框 ----------
    self.topBox = [[UIView alloc] initWithFrame:CGRectMake(pad, top, w - pad * 2, topH)];
    self.topBox.backgroundColor = CLR_CARD;
    self.topBox.layer.cornerRadius = 14;
    [self.view addSubview:self.topBox];

    [self buildTopBox:topH width:w - pad * 2];

    // ---------- 中框 ----------
    self.midBox = [[UIView alloc] initWithFrame:
                   CGRectMake(pad, top + topH + gap, w - pad * 2, midH)];
    self.midBox.backgroundColor = CLR_CARD;
    self.midBox.layer.cornerRadius = 14;
    [self.view addSubview:self.midBox];

    UILabel *midTitle = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, 120, 18)];
    midTitle.text = @"运行日志";
    midTitle.font = [UIFont boldSystemFontOfSize:13];
    midTitle.textColor = CLR_TEXT;
    [self.midBox addSubview:midTitle];

    self.logView = [[UITextView alloc] initWithFrame:
                    CGRectMake(10, 32, w - pad * 2 - 20, midH - 42)];
    self.logView.editable = NO;
    self.logView.font = [UIFont fontWithName:@"Menlo" size:10.5];
    self.logView.backgroundColor = [UIColor colorWithRed:0.97 green:0.98 blue:0.99 alpha:1.0];
    self.logView.textColor = CLR_SUB;
    self.logView.layer.cornerRadius = 8;
    self.logView.textContainerInset = UIEdgeInsetsMake(6, 6, 6, 6);
    [self.midBox addSubview:self.logView];

    // ---------- 下框 ----------
    self.botBox = [[UIView alloc] initWithFrame:
                   CGRectMake(pad, top + topH + midH + gap * 2, w - pad * 2, botH)];
    self.botBox.backgroundColor = CLR_CARD;
    self.botBox.layer.cornerRadius = 14;
    [self.view addSubview:self.botBox];

    UILabel *botTitle = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, 120, 18)];
    botTitle.text = @"使用教程";
    botTitle.font = [UIFont boldSystemFontOfSize:13];
    botTitle.textColor = CLR_TEXT;
    [self.botBox addSubview:botTitle];

    self.tutorialView = [[UITextView alloc] initWithFrame:
                         CGRectMake(10, 32, w - pad * 2 - 20, botH - 42)];
    self.tutorialView.editable = NO;
    self.tutorialView.font = [UIFont systemFontOfSize:11.5];
    self.tutorialView.backgroundColor = [UIColor clearColor];
    self.tutorialView.textColor = CLR_SUB;
    self.tutorialView.textContainerInset = UIEdgeInsetsMake(4, 4, 4, 4);
    [self.botBox addSubview:self.tutorialView];
}

- (void)buildTopBox:(CGFloat)boxH width:(CGFloat)bw
{
    CGFloat inner = bw - 28;
    CGFloat y = 12;

    // 标题 + 当前版本
    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, y, inner * 0.55, 20)];
    self.titleLabel.text = self.appInfo.displayName;
    self.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    self.titleLabel.textColor = CLR_TEXT;
    [self.topBox addSubview:self.titleLabel];

    self.curLabel = [[UILabel alloc] initWithFrame:CGRectMake(14 + inner * 0.55, y, inner * 0.45, 20)];
    self.curLabel.textAlignment = NSTextAlignmentRight;
    self.curLabel.font = [UIFont systemFontOfSize:11];
    self.curLabel.textColor = CLR_SUB;
    [self.topBox addSubview:self.curLabel];
    y += 24;

    // 两列表头
    self.displayCaption = [[UILabel alloc] initWithFrame:CGRectMake(14, y, (inner - 10) / 2, 16)];
    self.displayCaption.text = @"显示版本";
    self.displayCaption.font = [UIFont systemFontOfSize:11];
    self.displayCaption.textColor = CLR_SUB;
    [self.topBox addSubview:self.displayCaption];

    self.reportCaption = [[UILabel alloc] initWithFrame:
                          CGRectMake(14 + (inner - 10) / 2 + 10, y, (inner - 10) / 2, 16)];
    self.reportCaption.text = @"上报版本（登录看这个）";
    self.reportCaption.font = [UIFont systemFontOfSize:11];
    self.reportCaption.textColor = CLR_SUB;
    [self.topBox addSubview:self.reportCaption];
    y += 18;

    // 两个输入框
    CGFloat fw = (inner - 10) / 2;
    CGFloat fh = 42;
    self.displayField = [self makeField:@"8.0.99"];
    self.displayField.frame = CGRectMake(14, y, fw, fh);
    [self.topBox addSubview:self.displayField];

    self.reportField = [self makeField:@"8.0.99.99"];
    self.reportField.frame = CGRectMake(14 + fw + 10, y, fw, fh);
    [self.topBox addSubview:self.reportField];
    y += fh + 10;

    // 三个按钮
    CGFloat bwid = (inner - 16) / 3.0;
    CGFloat bh = 40;

    self.patchBtn = [self makeButton:@"改写版本" color:CLR_GREEN action:@selector(onPatch)];
    self.patchBtn.frame = CGRectMake(14, y, bwid, bh);
    [self.topBox addSubview:self.patchBtn];

    self.rebuildBtn = [self makeButton:@"重建缓存" color:CLR_ORANGE action:@selector(onRebuild)];
    self.rebuildBtn.frame = CGRectMake(14 + bwid + 8, y, bwid, bh);
    [self.topBox addSubview:self.rebuildBtn];

    self.restoreBtn = [self makeButton:@"还原版本" color:CLR_GRAY action:@selector(onRestore)];
    self.restoreBtn.frame = CGRectMake(14 + (bwid + 8) * 2, y, bwid, bh);
    // 保持可点：没备份时点击会给出明确提示，而不是毫无反应
    self.restoreBtn.enabled = YES;
    self.restoreBtn.alpha = 1.0;
    [self.topBox addSubview:self.restoreBtn];
    y += bh + 10;

    // 结果条
    CGFloat bannerH = boxH - y - 12;
    if (bannerH < 28) bannerH = 28;
    self.resultBanner = [[UILabel alloc] initWithFrame:CGRectMake(14, y, inner, bannerH)];
    self.resultBanner.numberOfLines = 2;
    self.resultBanner.textAlignment = NSTextAlignmentCenter;
    self.resultBanner.font = [UIFont systemFontOfSize:11.5];
    self.resultBanner.textColor = CLR_SUB;
    self.resultBanner.backgroundColor = [UIColor colorWithRed:0.97 green:0.98 blue:0.99 alpha:1.0];
    self.resultBanner.layer.cornerRadius = 8;
    self.resultBanner.clipsToBounds = YES;
    self.resultBanner.text = @"等待操作";
    [self.topBox addSubview:self.resultBanner];
}

- (UITextField *)makeField:(NSString *)ph
{
    UITextField *f = [[UITextField alloc] init];
    f.placeholder = ph;
    f.textAlignment = NSTextAlignmentCenter;
    f.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    f.textColor = CLR_TEXT;
    f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.spellCheckingType = UITextSpellCheckingTypeNo;
    f.backgroundColor = [UIColor colorWithRed:0.95 green:0.97 blue:0.98 alpha:1.0];
    f.layer.cornerRadius = 9;
    f.layer.borderWidth = 1;
    f.layer.borderColor = [UIColor colorWithRed:0.88 green:0.91 blue:0.93 alpha:1].CGColor;
    return f;
}

- (UIButton *)makeButton:(NSString *)title color:(UIColor *)color action:(SEL)sel
{
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    b.backgroundColor = color;
    b.layer.cornerRadius = 9;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

#pragma mark - 日志 / 结果

- (void)log:(NSString *)line
{
    NSLog(@"[AppVerFix] %@", line);
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.logs addObject:line];
        if (self.logs.count > 200) [self.logs removeObjectAtIndex:0];
        self.logView.text = [self.logs componentsJoinedByString:@"\n"];
        NSRange r = NSMakeRange(self.logView.text.length, 0);
        [self.logView scrollRangeToVisible:r];
    });
}

- (void)setResult:(NSString *)text color:(UIColor *)color
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.resultBanner.textColor = color;
        self.resultBanner.text = text;
    });
}

#pragma mark - 加载分析

- (void)loadAnalysis
{
    NSString *path = self.appInfo.bundlePath;

    [self log:[NSString stringWithFormat:@"[i] 应用：%@", self.appInfo.displayName]];
    [self log:[NSString stringWithFormat:@"[i] BundleID：%@", self.appInfo.bundleID]];
    [self log:[NSString stringWithFormat:@"[i] 路径：%@", path]];

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        WVFAnalysis *a = [WVFAnalyzer analyze:path];

        dispatch_async(dispatch_get_main_queue(), ^{
            self.analysis = a;
            [self applyAnalysis:a];
        });

        // ① 先找历史备份（重新进入时可以直接还原，不必重新改一次）
        NSString *existing = [WVFPatcher latestBackupForApp:path];
        BOOL sameAsBackup = [WVFPatcher appInfoMatchesBackup:existing forApp:path];

        if (existing.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.backupName = existing;
                [self log:[NSString stringWithFormat:@"[i] 找到历史备份：%@", existing]];
                if (sameAsBackup) {
                    [self log:@"[i] 当前版本与备份一致（未改动）"];
                } else {
                    [self log:@"[i] 当前版本已被改过，可以点「还原版本」恢复"];
                }
                [self setResult:sameAsBackup
                                ? @"已加载历史备份"
                                : @"当前已改过，可点「还原版本」"
                        color:CLR_SUB];
            });
            return;
        }

        // ② 没有历史备份 → 新建一个
        NSString *err = nil;
        NSString *name = [WVFPatcher backupInfoPlist:path error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (name) {
                self.backupName = name;
                [self log:[NSString stringWithFormat:@"[+] 已自动备份：%@", name]];
                [self setResult:@"已备份，可以直接改写" color:CLR_SUB];
            } else {
                [self log:[NSString stringWithFormat:@"[!] 备份失败：%@", err ?: @"未知"]];
                [self setResult:@"备份失败，请谨慎操作" color:CLR_RED];
            }
        });
    });
}

- (void)applyAnalysis:(WVFAnalysis *)a
{
    if (!a.canPatch) {
        [self log:[NSString stringWithFormat:@"[!] %@", a.hint ?: @"无法识别版本字段"]];
        [self setResult:a.hint ?: @"无法识别版本字段" color:CLR_RED];
        self.patchBtn.enabled = NO;
        self.patchBtn.alpha = 0.5;
        return;
    }

    // 当前版本
    self.curLabel.text = [NSString stringWithFormat:@"当前 %@",
                          a.displayValue.length ? a.displayValue : @"-"];

    // 推荐值：显示版本推到 x.y.99
    NSString *recDisplay = [WVFAnalyzer recommendFor:a.displayValue];
    self.displayField.text = recDisplay;

    self.displayCaption.text = a.displayKey ?: @"显示版本";

    if (a.reportKey) {
        self.reportCaption.text = a.reportKey;
        NSString *recReport = [WVFAnalyzer recommendFor:a.reportValue];
        // 上报版本通常四段，末段保持
        NSArray *cur = [a.reportValue componentsSeparatedByString:@"."];
        if (cur.count >= 4) {
            NSMutableArray *p = [cur mutableCopy];
            p[2] = @"99";
            recReport = [p componentsJoinedByString:@"."];
        }
        self.reportField.text = recReport;
        self.reportField.hidden = NO;
        self.reportCaption.hidden = NO;

        [self log:[NSString stringWithFormat:@"[i] 显示版本：%@ = %@", a.displayKey, a.displayValue]];
        [self log:[NSString stringWithFormat:@"[i] 上报版本：%@ = %@", a.reportKey, a.reportValue]];
        [self log:[NSString stringWithFormat:@"[i] 建议改为：%@ / %@", recDisplay, recReport]];
        [self log:@"[i] 两个都会写，登录校验通常看后者"];
    } else {
        self.reportField.hidden = YES;
        self.reportCaption.hidden = YES;
        // 单列时把显示版本框拉宽
        CGFloat w = self.topBox.bounds.size.width - 28;
        self.displayField.frame = CGRectMake(14, self.displayField.frame.origin.y, w, 42);
        self.displayCaption.text = [NSString stringWithFormat:@"%@（唯一版本字段）", a.displayKey];

        [self log:[NSString stringWithFormat:@"[i] 只找到 %@ = %@", a.displayKey, a.displayValue]];
        [self log:[NSString stringWithFormat:@"[i] 建议改为：%@", recDisplay]];
    }

    [self setResult:@"已推荐新版本，可直接点「改写版本」" color:CLR_SUB];
    [self buildTutorial:a];
}

- (void)buildTutorial:(WVFAnalysis *)a
{
    BOOL hasReport = (a.reportKey.length > 0);
    NSString *app = self.appInfo.displayName ?: @"目标应用";

    NSString *t = [NSString stringWithFormat:
        @"① 点「改写版本」（绿色）\n"
        @"   会自动写 %@%@\n\n"
        @"② 点「重建缓存」（橙色）\n"
        @"   黑屏刷新几秒属正常现象\n\n"
        @"③ 黑屏结束后，从后台切回 %@\n"
        @"   确认能否正常打开、登录\n\n"
        @"④ 确认没问题后，才点「还原版本」（灰色）\n"
        @"   已完成的登录不受影响，图标也会恢复正常",
        a.displayKey ?: @"版本字段",
        hasReport ? [NSString stringWithFormat:@" 和 %@", a.reportKey] : @"",
        app];

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:t];
    [attr addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:11.5]
                 range:NSMakeRange(0, t.length)];
    [attr addAttribute:NSForegroundColorAttributeName value:CLR_SUB
                 range:NSMakeRange(0, t.length)];

    // 高亮步骤关键词
    for (NSString *kw in @[@"「改写版本」", @"「重建缓存」", @"「还原版本」"]) {
        NSRange r = [t rangeOfString:kw];
        if (r.location != NSNotFound) {
            [attr addAttribute:NSForegroundColorAttributeName value:CLR_TEXT range:r];
            [attr addAttribute:NSFontAttributeName
                         value:[UIFont boldSystemFontOfSize:11.5] range:r];
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        self.tutorialView.attributedText = attr;
    });
}

#pragma mark - ① 改写版本

- (void)onPatch
{
    if (!self.analysis || !self.analysis.canPatch) {
        [self setResult:@"版本字段无法识别，不能改写" color:CLR_RED];
        return;
    }
    if (!self.backupName) {
        [self setResult:@"备份还没完成，请稍等" color:CLR_ORANGE];
        return;
    }

    NSString *dv = [self.displayField.text stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *rv = [self.reportField.text stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (!dv.length) {
        [self setResult:@"显示版本不能为空" color:CLR_RED];
        return;
    }

    NSMutableDictionary *changes = [NSMutableDictionary dictionary];
    changes[self.analysis.displayKey] = dv;
    if (self.analysis.reportKey.length && rv.length) {
        changes[self.analysis.reportKey] = rv;
    }

    self.patchBtn.enabled = NO;
    [self setResult:@"正在写入…" color:CLR_SUB];

    [self log:@"---- 开始改写 ----"];

    NSString *path = self.appInfo.bundlePath;
    __weak typeof(self) ws = self;

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *err = nil;
        BOOL ok = [WVFPatcher applyInfoChanges:changes toApp:path error:&err];

        dispatch_async(dispatch_get_main_queue(), ^{
            ws.patchBtn.enabled = YES;
            if (ok) {
                [ws log:[NSString stringWithFormat:@"[+] 写入成功：%@", changes]];
                for (NSString *k in changes) {
                    [ws log:[NSString stringWithFormat:@"    %@ = %@", k, changes[k]]];
                }
                [ws setResult:[NSString stringWithFormat:@"✓ 改写完成 → 下一步点「重建缓存」"]
                        color:CLR_GREEN];
                ws.restoreBtn.enabled = YES;
                ws.restoreBtn.alpha = 1.0;
            } else {
                for (NSString *line in [(err ?: @"未知") componentsSeparatedByString:@"\n"]) {
                    if (line.length) [ws log:[NSString stringWithFormat:@"[x] %@", line]];
                }
                // 把 helper 的 stderr 也读回来
                NSString *hl = @"/var/mobile/Documents/AppVerFix/helper.log";
                NSString *hlog = [NSString stringWithContentsOfFile:hl
                                                          encoding:NSUTF8StringEncoding
                                                             error:NULL];
                if (hlog.length) {
                    for (NSString *line in [hlog componentsSeparatedByString:@"\n"]) {
                        if (line.length) [ws log:[NSString stringWithFormat:@"[helper] %@", line]];
                    }
                }
                [ws setResult:[NSString stringWithFormat:@"✗ 写入失败，点看日志"] color:CLR_RED];
            }
        });
    });
}

#pragma mark - ② 重建缓存

- (void)onRebuild
{
    self.rebuildBtn.enabled = NO;
    [self setResult:@"正在重建缓存，即将黑屏…" color:CLR_ORANGE];
    [self log:@"---- 开始重建缓存 ----"];

    __weak typeof(self) ws = self;
    [WVFIconCache rebuildWithLog:^(NSString *line) {
        [ws log:line];
    } completion:^(BOOL ok, NSString *msg) {
        ws.rebuildBtn.enabled = YES;
        if (ok) {
            [ws setResult:[NSString stringWithFormat:
                           @"✓ 重建完成 · 黑屏后从后台打开 %@",
                           ws.appInfo.displayName]
                    color:CLR_GREEN];
            ws.restoreBtn.enabled = YES;
            ws.restoreBtn.alpha = 1.0;
        } else {
            [ws setResult:[NSString stringWithFormat:@"✗ %@", msg] color:CLR_RED];
        }
    }];
}

#pragma mark - ③ 还原

- (void)onRestore
{
    // 兜底：如果内存里没记，再去磁盘找一次
    if (!self.backupName) {
        NSString *found = [WVFPatcher latestBackupForApp:self.appInfo.bundlePath];
        if (found.length) {
            self.backupName = found;
            [self log:[NSString stringWithFormat:@"[i] 从磁盘找到备份：%@", found]];
        }
    }

    if (!self.backupName) {
        [self setResult:@"没有找到备份文件" color:CLR_RED];
        [self log:@"[!] 备份目录 /var/mobile/Documents/AppVerFix/backup 里没有这个应用的备份"];
        UIAlertController *tip = [UIAlertController
            alertControllerWithTitle:@"没有备份"
                             message:@"这个应用还没有备份过。\n\n先点「改写版本」会自动备份，然后再来还原；或者备份目录被清理了。"
                      preferredStyle:UIAlertControllerStyleAlert];
        [tip addAction:[UIAlertAction actionWithTitle:@"知道了"
                                                style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:tip animated:YES completion:nil];
        return;
    }

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:@"还原到改前版本"
                         message:[NSString stringWithFormat:
                                  @"将用备份恢复 %@。\n已登录的会话不受影响，但图标要重建缓存才恢复。",
                                  self.appInfo.displayName]
                  preferredStyle:UIAlertControllerStyleAlert];

    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定还原"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *x) {
        ws.restoreBtn.enabled = NO;
        [ws setResult:@"正在还原…" color:CLR_SUB];
        [ws log:@"---- 开始还原 ----"];

        NSString *path = ws.appInfo.bundlePath;
        NSString *bk = ws.backupName;

        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            NSString *err = nil;
            BOOL ok = [WVFPatcher restoreBackup:bk toApp:path error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                ws.restoreBtn.enabled = YES;
                if (ok) {
                    [ws log:@"[+] 已还原到改前版本"];
                    [ws setResult:@"✓ 已还原 · 请再点一次「重建缓存」" color:CLR_GREEN];
                } else {
                    [ws log:[NSString stringWithFormat:@"[x] 还原失败：%@", err ?: @"未知"]];
                    [ws setResult:[NSString stringWithFormat:@"✗ 还原失败：%@", err ?: @"未知"]
                            color:CLR_RED];
                }
            });
        });
    }]];

    [self presentViewController:ac animated:YES completion:nil];
}

@end
