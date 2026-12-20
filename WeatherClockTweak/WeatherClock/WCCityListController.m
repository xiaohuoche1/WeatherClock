#import "WCCityListController.h"
#import <CoreFoundation/CoreFoundation.h>

static NSString *const kWCSuiteName = @"com.jiboteng.weatherclock";
static NSString *const kWCReloadNotify = @"com.jiboteng.weatherclock.reload";
static NSString *const kWCCityListKey = @"WCCityList";
static NSString *const kWCCityKey1 = @"WCWeatherCity";
static NSString *const kWCCityKey2 = @"WCWeatherCity2";
static const NSInteger kWCMaxCities = 8;

@interface WCCityListController () <UITableViewDataSource, UITableViewDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *cities;
@property (nonatomic, assign) UIBarButtonItem *navEditItem;
@end

@implementation WCCityListController

#pragma mark - 数据

- (void)loadCities {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSMutableArray<NSMutableDictionary *> *list = [NSMutableArray array];
    NSArray *raw = [d objectForKey:kWCCityListKey];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id it in raw) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            id n = ((NSDictionary *)it)[@"n"];
            if (![n isKindOfClass:[NSString class]]) continue;
            NSString *name = [(NSString *)n stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length == 0) continue;
            id on = ((NSDictionary *)it)[@"on"];
            BOOL enabled = on ? [on boolValue] : YES;
            [list addObject:[@{@"n": name, @"on": @(enabled)} mutableCopy]];
        }
    }
    // 首次进入：把旧的「天气城市 / 第二城市」搬过来，避免用户重填
    if (list.count == 0) {
        NSString *c1 = [[d stringForKey:kWCCityKey1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *c2 = [[d stringForKey:kWCCityKey2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (c1.length) [list addObject:[@{@"n": c1, @"on": @YES} mutableCopy]];
        if (c2.length) [list addObject:[@{@"n": c2, @"on": @YES} mutableCopy]];
    }
    self.cities = list;
}

- (void)save {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:[self.cities copy] forKey:kWCCityListKey];
    // 同步第一个城市到旧字段，保证「未开轮播」的单城市路径也能拿到
    if (self.cities.count) {
        id first = self.cities.firstObject[@"n"];
        if ([first isKindOfClass:[NSString class]] && [(NSString *)first length]) {
            [d setObject:first forKey:kWCCityKey1];
        }
    }
    CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kWCReloadNotify, NULL, NULL, true);
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.title = @"城市列表";

    UITableView *tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.dataSource = self;
    tv.delegate = self;
    [self.view addSubview:tv];
    self.table = tv;

    UIBarButtonItem *add =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(addCity)];
    UIBarButtonItem *edit =
        [[UIBarButtonItem alloc] initWithTitle:@"编辑"
                                        style:UIBarButtonItemStylePlain
                                       target:self
                                       action:@selector(toggleEditing)];
    self.navEditItem = edit;
    // 编辑挪到右边和「+」并排，左边留给系统返回按钮，别再被编辑按钮顶掉
    self.navigationItem.rightBarButtonItems = @[add, edit];

    [self loadCities];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 被 push 上来时导航栏自带返回；如果是单独弹出（没有上一页），补一个「关闭」
    BOOL pushed = self.navigationController.viewControllers.count > 1;
    if (!pushed && !self.navigationItem.leftBarButtonItem) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                             style:UIBarButtonItemStylePlain
                                            target:self
                                            action:@selector(closeSelf)];
    }
}

- (void)closeSelf {
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else if (self.navigationController) {
        [self.navigationController dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)toggleEditing {
    BOOL editing = !self.table.editing;
    [self.table setEditing:editing animated:YES];
    self.navEditItem.title = editing ? @"完成" : @"编辑";
}

#pragma mark - 增删

- (void)addCity {
    if ((NSInteger)self.cities.count >= kWCMaxCities) {
        [self toast:@"最多 8 个城市"];
        return;
    }
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"添加城市"
                                                               message:@"填区县或城市名，同名区县可写「广东白云区」或 9 位城市码"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"如 朔州 / 怀仁 / 广东白云区";
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        WCCityListController *s = self;
        if (!s) return;
        NSString *name = [[[al textFields] firstObject].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) return;
        for (NSDictionary *e in s.cities) {
            if ([[e[@"n"] description] isEqualToString:name]) {
                [s toast:@"这个城市已经在列表里了"];
                return;
            }
        }
        [s.cities addObject:[@{@"n": name, @"on": @YES} mutableCopy]];
        [s save];
        [s.table reloadData];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)toast:(NSString *)text {
    UIAlertController *al = [UIAlertController alertControllerWithTitle:nil message:text
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)switchChanged:(UISwitch *)sw {
    NSInteger row = sw.tag;
    if (row < 0 || row >= (NSInteger)self.cities.count) return;
    self.cities[(NSUInteger)row][@"on"] = @(sw.isOn);
    [self save];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.cities.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @"参与轮播的城市（从上到下就是轮播顺序）";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"打开的城市会按上面的顺序轮流显示，间隔和方向在上一页设置；关掉的城市保留在列表里但不参与轮播。点右上角「+」添加，左滑或进编辑模式删除，拖右侧 ≡ 排序。最多 8 个。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"WCCityCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    UISwitch *sw = nil;
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        sw = [[UISwitch alloc] init];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        sw = (UISwitch *)cell.accessoryView;
    }
    NSDictionary *e = self.cities[(NSUInteger)indexPath.row];
    cell.textLabel.text = [e[@"n"] description];
    sw.tag = indexPath.row;
    sw.on = [e[@"on"] boolValue];
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
           editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleDelete;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
                                            forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [self.cities removeObjectAtIndex:(NSUInteger)indexPath.row];
    [self save];
    [tableView reloadData];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
                                                 toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSMutableDictionary *item = self.cities[(NSUInteger)sourceIndexPath.row];
    [self.cities removeObjectAtIndex:(NSUInteger)sourceIndexPath.row];
    NSUInteger to = (NSUInteger)destinationIndexPath.row;
    if (to > self.cities.count) to = self.cities.count;
    [self.cities insertObject:item atIndex:to];
    [self save];
    [tableView reloadData];
}

@end