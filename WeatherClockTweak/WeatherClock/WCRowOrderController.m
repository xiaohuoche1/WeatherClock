#import "WCRowOrderController.h"
#import <CoreFoundation/CoreFoundation.h>

static NSString *const kWCSuiteName = @"com.jiboteng.weatherclock";
static NSString *const kWCRowOrderKey = @"WCRowOrder";
static NSString *const kWCRowOrderCustomKey = @"WCRowOrderCustom";
static NSString *const kWCReloadNotify = @"com.jiboteng.weatherclock.reload";

@interface WCRowOrderController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSMutableArray<NSString *> *keys;
@end

@implementation WCRowOrderController

#pragma mark - 行 key 与中文名

+ (NSArray<NSString *> *)allKeys {
    return @[@"city", @"date", @"lunar", @"clock", @"holiday", @"ch1", @"ch2",
             @"speed", @"info", @"cycle", @"eta", @"bottom", @"status", @"resource",
             @"device", @"weather", @"music"];
}

+ (NSArray<NSString *> *)allTitles {
    return @[@"城市名", @"公历日期", @"农历行", @"时间（时钟）", @"节假日倒计时",
             @"自定义节日 1", @"自定义节日 2", @"实时网速", @"充电功率 / 电流",
             @"循环次数 / 电池温度", @"充电剩余时间", @"开机时长 / 更新时间",
             @"状态行（闹钟）", @"存储 / 内存", @"机型 · iOS", @"天气区块",
             @"音乐 / 歌词条"];
}

+ (NSString *)titleForKey:(NSString *)key {
    NSArray *keys = [self allKeys];
    NSArray *titles = [self allTitles];
    NSUInteger idx = [keys indexOfObject:key];
    return (idx != NSNotFound && idx < titles.count) ? titles[idx] : key;
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.title = @"卡片行顺序";

    UITableView *tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.dataSource = self;
    tv.delegate = self;
    tv.allowsSelection = NO;
    [self.view addSubview:tv];
    self.table = tv;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"恢复默认"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(resetToDefault)];

    [self loadKeys];
    // 常驻编辑态：只显示右侧拖动把手（editingStyle 返回 None，不会出现删除按钮）
    [tv setEditing:YES animated:NO];
}

- (void)loadKeys {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSArray *all = [[self class] allKeys];
    NSArray *saved = [d objectForKey:kWCRowOrderCustomKey];
    if ([saved isKindOfClass:[NSArray class]]) {
        for (id k in saved) {
            if ([k isKindOfClass:[NSString class]] && [all containsObject:k] && ![keys containsObject:k]) {
                [keys addObject:k];
            }
        }
    }
    for (NSString *k in all) if (![keys containsObject:k]) [keys addObject:k];
    self.keys = keys;
}

#pragma mark - 保存

- (void)save {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:[self.keys copy] forKey:kWCRowOrderCustomKey];
    [d setObject:@"custom" forKey:kWCRowOrderKey];
    CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kWCReloadNotify, NULL, NULL, true);
}

- (void)resetToDefault {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d removeObjectForKey:kWCRowOrderCustomKey];
    [d setObject:@"default" forKey:kWCRowOrderKey];
    CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kWCReloadNotify, NULL, NULL, true);
    [self loadKeys];
    [self.table reloadData];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.keys.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @"从上到下就是卡片上的显示顺序";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"按住每一行右侧的 ≡ 上下拖动即可调整，松手立刻保存并在卡片上生效；改过顺序后「行顺序」会自动切到「自定义」。想回到初始顺序点右上角「恢复默认」。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"WCRowOrderCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cellId];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.textLabel.textColor = [UIColor labelColor];
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    }
    NSString *key = self.keys[(NSUInteger)indexPath.row];
    cell.textLabel.text = [[self class] titleForKey:key];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)indexPath.row + 1];
    cell.detailTextLabel.textColor = [UIColor tertiaryLabelColor];
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
           editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView
    moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
           toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSString *key = self.keys[(NSUInteger)sourceIndexPath.row];
    [self.keys removeObjectAtIndex:(NSUInteger)sourceIndexPath.row];
    NSUInteger to = (NSUInteger)destinationIndexPath.row;
    if (to > self.keys.count) to = self.keys.count;
    [self.keys insertObject:key atIndex:to];
    [self save];
    [tableView reloadData];
}

@end