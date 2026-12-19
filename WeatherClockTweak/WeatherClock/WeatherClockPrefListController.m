- (void)showZoneHelp {
    if ([self presentedViewController]) return;
    NSString *msg =
        @"① 先打开「显示热区范围（红色框）」，屏幕上会出现一个红框。红框就是「点状态栏时间」能弹出卡片的范围。\n\n"
        @"② 用下面 4 个滑块把红框挪到状态栏时间那儿：左边界往右加大、上边界往下加大，宽度和高度决定能点的面积。\n\n"
        @"③ 调完关掉预览，点红框里任意位置试一下，能弹出卡片就成了。\n\n"
        @"④ 调乱了别慌，点「恢复默认热区」，回到 左 40 / 上 18 / 宽 70 / 高 25。";
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"热区调试怎么用"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"明白，不再提示"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self markZoneTipShown];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"恢复默认热区"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self markZoneTipShown];
        [self resetZoneDefaults];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)markZoneTipShown {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setBool:YES forKey:@"WCZoneTipShown"];
    [d synchronize];
}

#pragma mark - 行顺序

/// 打开「卡片行顺序」拖动排序页（类在同一个 bundle 里，用字符串取避免编译期耦合）
- (void)editRowOrder {
    Class cls = NSClassFromString(@"WCRowOrderController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

/// 打开「城市列表」管理页
- (void)editCityList {
    Class cls = NSClassFromString(@"WCCityListController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - 恢复默认

/// 状态栏时间块热区恢复默认（左 40 / 上 18 / 宽 70 / 高 25）
- (void)resetZoneDefaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setDouble:40.0 forKey:@"WCZoneX"];
    [d setDouble:18.0 forKey:@"WCZoneY"];
    [d setDouble:70.0 forKey:@"WCZoneW"];
    [d setDouble:25.0 forKey:@"WCZoneH"];
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
}

/// 灵动岛可点区与卡片位置恢复默认
- (void)resetIslandDefaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setDouble:88.0 forKey:@"WCIslandZoneW"];
    [d setDouble:32.0 forKey:@"WCIslandZoneH"];
    [d setDouble:0.0 forKey:@"WCIslandX"];
    [d setDouble:0.0 forKey:@"WCIslandY"];
    [d setDouble:230.0 forKey:@"WCIslandCardW"];
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
}

#pragma mark - 方案 / 备份 / 配色速选

- (void)wc_alert:(NSString *)title msg:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

/// 当前所有设置项的 key（从 specifiers 里取，避免手写清单漏项）
- (NSArray *)wc_allPreferenceKeys {
    NSMutableArray *keys = [NSMutableArray array];
    for (id spec in self.specifiers) {
        @try {
            NSString *k = [spec propertyForKey:@"key"];
            if ([k isKindOfClass:[NSString class]] && k.length && ![keys containsObject:k]) [keys addObject:k];
        } @catch (NSException *e) { }
    }
    return keys;
}

/// 把当前所有设置导出成字典
- (NSDictionary *)wc_snapshotPreferences {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *k in [self wc_allPreferenceKeys]) {
        id v = [d objectForKey:k];
        if (v) m[k] = v;
    }
    return m;
}

/// 把一份字典写回设置，写完刷新界面并通知 SpringBoard
- (void)wc_applySnapshot:(NSDictionary *)snap {
    if (![snap isKindOfClass:[NSDictionary class]] || snap.count == 0) return;
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSInteger n = 0;
    for (NSString *k in snap) {
        id v = snap[k];
        if (![k isKindOfClass:[NSString class]]) continue;
        if ([v isKindOfClass:[NSNull class]]) continue;
        if ([v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]]
            || [v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSDictionary class]]) {
            [d setObject:v forKey:k];
            n++;
        }
    }
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
    NSLog(@"[WeatherClock] 恢复设置 %ld 项", (long)n);
}

- (void)wc_savePresetSlot:(NSString *)slot {
    NSDictionary *snap = [self wc_snapshotPreferences];
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:snap forKey:[@"WCPreset" stringByAppendingString:slot]];
    [d synchronize];
    [self wc_alert:[NSString stringWithFormat:@"已存到方案 %@", slot]
               msg:[NSString stringWithFormat:@"记下了 %lu 项设置。以后点「应用方案 %@」一键切回来。", (unsigned long)snap.count, slot]];
}

- (void)wc_applyPresetSlot:(NSString *)slot {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSDictionary *snap = [d objectForKey:[@"WCPreset" stringByAppendingString:slot]];
    if (![snap isKindOfClass:[NSDictionary class]] || snap.count == 0) {
        [self wc_alert:@"这个方案还是空的" msg:@"先在下面「保存当前设置到方案…」存一次。"];
        return;
    }
    [self wc_applySnapshot:snap];
    [self wc_alert:[NSString stringWithFormat:@"已切换到方案 %@", slot]
               msg:[NSString stringWithFormat:@"恢复了 %lu 项设置，退回桌面点一下状态栏时间看看效果。", (unsigned long)snap.count]];
}

- (void)savePresetA { [self wc_savePresetSlot:@"A"]; }
- (void)savePresetB { [self wc_savePresetSlot:@"B"]; }
- (void)savePresetC { [self wc_savePresetSlot:@"C"]; }
- (void)applyPresetA { [self wc_applyPresetSlot:@"A"]; }
- (void)applyPresetB { [self wc_applyPresetSlot:@"B"]; }
- (void)applyPresetC { [self wc_applyPresetSlot:@"C"]; }

/// 导出：整份设置转成 JSON 文本复制到剪贴板
- (void)exportBackup {
    NSDictionary *snap = [self wc_snapshotPreferences];
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:&err];
    if (!data) {
        [self wc_alert:@"导出失败" msg:(err.localizedDescription ?: @"未知错误")];
        return;
    }
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    [UIPasteboard generalPasteboard].string = json;
    [self wc_alert:@"已复制到剪贴板"
               msg:[NSString stringWithFormat:@"共 %lu 项设置。粘到备忘录或发给自己存着；重装插件后复制这段文字，点「导入备份」粘回来就能恢复。", (unsigned long)snap.count]];
}

/// 导入：粘贴 JSON 文本，解析后写回
- (void)importBackup {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"导入备份"
                                                                message:@"把之前导出的那段文字整段粘进来"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"{\"WCEnabled\":true,...}";
        tf.font = [UIFont systemFontOfSize:13];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *text = ac.textFields.firstObject.text;
        NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
        NSError *err = nil;
        id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&err] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) {
            [self wc_alert:@"这段内容不对" msg:@"要粘贴「导出备份」复制出来的那整段文字，中间不要删改。"];
            return;
        }
        [self wc_applySnapshot:(NSDictionary *)obj];
        [self wc_alert:@"恢复完成" msg:[NSString stringWithFormat:@"写回了 %lu 项设置。", (unsigned long)[(NSDictionary *)obj count]]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

/// 常用颜色（名字好认，不用记十六进制）
- (NSArray *)wc_palette {
    return @[
        @[@"纯白", @"FFFFFF"], @[@"浅灰", @"F2F2F7"], @[@"深灰", @"1C1C1E"],
        @[@"纯黑", @"000000"], @[@"米黄", @"FBF3E4"], @[@"雾蓝", @"E8F0FB"],
        @[@"淡绿", @"E9F7EF"], @[@"淡粉", @"FDECEF"], @[@"莫兰迪灰", @"D8D3CD"],
        @[@"暖棕", @"6D4C41"], @[@"墨绿", @"1B4332"], @[@"藏蓝", @"1D3557"],
    ];
}

- (void)wc_showPaletteForKey:(NSString *)key title:(NSString *)title {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                               message:@"点一个颜色直接用，不用自己填色号"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *p in [self wc_palette]) {
        NSString *name = p[0], *hex = p[1];
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@   #%@", name, hex]
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
            [d setObject:hex forKey:key];
            [d synchronize];
            [self reloadSpecifiers];
            WCPostReloadNotify();
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.view;
    ac.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2,
                                                            self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickBgColor { [self wc_showPaletteForKey:kWCCardBgKey title:@"挑一个背景色"]; }
- (void)pickTextColor { [self wc_showPaletteForKey:kWCCardTextKey title:@"挑一个文字色"]; }

/// 打开「拖动调整位置」页
- (void)editCardPosition {
    Class cls = NSClassFromString(@"WCCardDragController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - 赞助

/// 弹出微信收款码，用户用微信扫一扫付款
- (void)showSponsor {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImageView *qr = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"SponsorQR.png" inBundle:[NSBundle bundleForClass:[self class]] compatibleWithTraitCollection:nil]];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToConstant:272.0],
        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

/// 关闭收款码弹层
- (void)closeSponsorPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

/// 加入 QQ 群：优先 QQ 群名片深链，失败退回网页
- (void)joinQQGroup {
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
            }
        }];
        return;
    }
}

- (void)dismissSponsor {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end