//
//  WVFRootViewController.m
//  首页：已安装 App 列表
//

#import "WVFRootViewController.h"
#import "WVFAppScanner.h"
#import "WVFDetailViewController.h"
#import <objc/runtime.h>

#define CLR_BG      [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0]
#define CLR_CARD    [UIColor whiteColor]
#define CLR_TEXT    [UIColor colorWithRed:0.13 green:0.16 blue:0.20 alpha:1.0]
#define CLR_SUB     [UIColor colorWithRed:0.47 green:0.52 blue:0.57 alpha:1.0]
#define CLR_GREEN   [UIColor colorWithRed:0.07 green:0.72 blue:0.42 alpha:1.0]

@interface WVFRootViewController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UISearchBar *search;
@property (nonatomic, strong) NSArray<WVFAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<WVFAppInfo *> *shown;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation WVFRootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = CLR_BG;
    self.title = @"应用版本修改";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.automaticallyAdjustsScrollViewInsets = NO;

    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    // edgesForExtendedLayout = None 时 (0,0) 已在导航栏下方
    CGFloat top = 0;

    // 顶部说明
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(16, top + 10, w - 32, 20)];
    tip.text = @"选择要修改版本的应用";
    tip.font = [UIFont systemFontOfSize:12];
    tip.textColor = CLR_SUB;
    [self.view addSubview:tip];

    // 搜索框
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(8, top + 34, w - 16, 44)];
    self.search.placeholder = @"搜索应用名或 Bundle ID";
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    self.search.delegate = self;
    [self.view addSubview:self.search];
    top = top + 84;

    // 列表
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, top, w, h - top)
                                              style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.backgroundColor = CLR_BG;
    self.table.separatorInset = UIEdgeInsetsMake(0, 62, 0, 0);
    self.table.rowHeight = 64;
    [self.view addSubview:self.table];

    // 加载中
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.center = CGPointMake(w / 2, h / 2);
    [self.view addSubview:self.spinner];
    [self.spinner startAnimating];

    // 空状态
    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectMake(30, h / 2 - 30, w - 60, 60)];
    self.emptyLabel.text = @"没找到应用\n请确认已用巨魔安装本工具";
    self.emptyLabel.numberOfLines = 2;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:13];
    self.emptyLabel.textColor = CLR_SUB;
    self.emptyLabel.hidden = YES;
    [self.view addSubview:self.emptyLabel];

    [self reload];
}

- (void)reload
{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSArray<WVFAppInfo *> *apps = [WVFAppScanner scanAllApps];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            self.allApps = apps;
            self.shown = apps;
            [self.table reloadData];
            self.emptyLabel.hidden = (apps.count > 0);
        });
    });
}

#pragma mark - 搜索

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text
{
    if (!text.length) {
        self.shown = self.allApps;
    } else {
        NSPredicate *p = [NSPredicate predicateWithFormat:
            @"displayName CONTAINS[cd] %@ OR bundleID CONTAINS[cd] %@", text, text];
        self.shown = [self.allApps filteredArrayUsingPredicate:p];
    }
    [self.table reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [searchBar resignFirstResponder];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.shown.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *rid = @"app";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:rid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                     reuseIdentifier:rid];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.backgroundColor = CLR_CARD;
    }

    WVFAppInfo *a = self.shown[indexPath.row];
    cell.textLabel.text = a.displayName;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
    cell.textLabel.textColor = CLR_TEXT;

    NSString *ver = a.shortVersion.length ? a.shortVersion : @"-";
    NSString *tag = a.isSystemApp ? @"系统" : @"用户";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  ·  %@  ·  %@",
                                 a.bundleID, ver, tag];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
    cell.detailTextLabel.textColor = CLR_SUB;

    cell.imageView.image = a.icon ?: [self placeholderIcon];

    return cell;
}

- (UIImage *)placeholderIcon
{
    static UIImage *img;
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40)
                                                    cornerRadius:9];
    [[UIColor colorWithRed:0.88 green:0.91 blue:0.94 alpha:1.0] setFill];
    [p fill];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    WVFAppInfo *a = self.shown[indexPath.row];

    WVFDetailViewController *vc = [[WVFDetailViewController alloc] init];
    vc.appInfo = a;
    [self.navigationController pushViewController:vc animated:YES];
}

@end
