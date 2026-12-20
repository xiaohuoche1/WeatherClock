# 时间卡片 WeatherClock 2.4.0 · 源码说明

越狱插件（Theos 工程）。点状态栏时间块弹出天气时钟卡片，也可从灵动岛弹出，或在锁屏常驻显示。
作者：季伯腾 · 适配 iOS 15.0–17.3.1 · 无根（rootless）/ 隐根（roothide）双包。

## 目录

```
WeatherClockTweak/
├─ Makefile                     # ARCHS = arm64 arm64e，TARGET 16.0:15.0
├─ control                      # 包信息（2.4.0）
├─ README.md                    # 本文件
├─ layout/Library/PreferenceLoader/Preferences/WeatherClock.plist
├─ Resources/
│  ├─ Root.plist                # 设置面板（9 大分区）
│  ├─ Info.plist                # 设置包版本 2.4.0
│  ├─ Icon.png / @2x / @3x      # 设置页条目图标（29 / 58 / 87，真 PNG）
│  └─ SponsorQR.png
└─ WeatherClock/
   ├─ Tweak.m                   # SpringBoard 注入：呼出、热区、锁屏常驻卡
   ├─ WeatherClockView.m        # 卡片视图：布局、主题、动效、充电曲线
   ├─ WeatherManager.m          # 天气取数与降级链、按城市请求队列
   ├─ WCWeatherKitClient.m/.h   # 苹果 WeatherKit 同源客户端（系统令牌 / 自签 JWT）
   ├─ WCWeatherFXView.m/.h      # 雨丝 / 飘雪 / 阳光 / 云影 / 雷闪
   ├─ WeatherClockPrefs.m/.h    # 偏好键
   ├─ WeatherClockPrefListController.m   # 设置主控制器
   ├─ WCCityListController / WCRowOrderController / WCCardDragController
   ├─ BatteryInfo / DeviceStatus / SpeedMonitor / NowPlaying / RainAlert
   └─ Headers/Preferences/PSListController.h
```

## 天气数据源（2.4.0）

1. **苹果 WeatherKit（首选，与系统天气 App 同源）**：`WCWeatherKitClient` 扫描系统天气容器
   `Library/Preferences/com.apple.weather.plist` 取 `wdsAuthToken`，请求
   `https://weatherkit.apple.com/api/v1/weather/{lang}/{lat}/{lon}?dataSets=currentWeather,forecastDaily,forecastHourly`。
   令牌约 30 天轮换一次，401/403 会立即重扫；也可在设置里配 `WKServiceID / WKKeyID / WKTeamID / WKP8Path` 自签 JWT 兜底。
2. **中国天气网 d1** `http://d1.weather.com.cn/weather_index/{code}.html`（必须带 Referer）——有 AQI，无日出日落。
3. **itboy** `http://t.weather.itboy.net/api/weather/city/{code}`（仅 http）。
4. **Open-Meteo** `https://api.open-meteo.com/v1/forecast`（最后兜底，WMO 码换算中文）。

城市 → 坐标走 `geocoding-api.open-meteo.com`；城市码走 `toy1.weather.com.cn`。
缓存：内存 10 分钟、磁盘 6 小时（stale-while-revalidate）；各请求超时 8 秒。

## 编译

不要求本机工具链，出包一律走 GitHub Actions（仓库 `.github/workflows/build.yml`）：

```bash
curl -X POST -H "Authorization: token $TOKEN" \
  https://api.github.com/repos/xiaohuoche1/WeatherClock/actions/workflows/build.yml/dispatches \
  -d '{"ref":"wc240"}'
```

产物为 `com.jiboteng.weatherclock_<版本>-1_iphoneos-{rootless,roothide}.deb`。
本地若已有 Theos，等价命令：`make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0`。

## 已知限制

- 卡片跑在 SpringBoard 独立窗口，采不到背后壁纸，所以「毛玻璃 / 液态玻璃」是四层自绘，不是 `UIVisualEffectView`。
- WeatherKit 依赖系统天气 App 的令牌；若长期不打开系统天气、又关了它的后台刷新，会自动降级到国内源（数据变糙但不报错）。
- 锁屏常驻卡片依赖 `SBLockScreenManager` 私有方法，已留 `isLockScreenShowing` 兜底。
- 2.4.0 的 WeatherKit 链路尚未经过长时间真机跑测。

## 版本记录

- 2.4.1：修天气温度异常（同名区县串省 → 坐标错），改 Apple 地理编码 + 清旧坐标缓存；自动定位与定位自检下线；新增 2.4.1 更新弹窗。
- 2.4.0（本轮）：自动定位与定位自检下线，天气只按设置里填写的城市取（越狱机 SpringBoard 拿不到定位授权，自动定位只能落 IP 级，精度反而干扰判断）。
- 2.4.0：天气改 WeatherKit 同源 + 四层降级；新增「自动定位」（CLLocationManager，默认开，失败回退手动城市）；地理编码改用 Apple 地理编码（旧坐标缓存 v1→v2 清空，修同名区县串省导致预报温度离谱）；按城市请求队列与代次；体感温度用 `temperatureApparent`；图标换新（29/58/87 真 PNG）；包信息整理（`Architecture: iphoneos-arm64`）。
- 2.3.17：删电池温度诊断入口。
- 2.3.16：电池温度按 0.01℃ 单位重算，双键交叉校验。
- 2.3.14：液态玻璃主题预设。
- 2.3.13：天气氛围动效、时段换肤、充电曲线。
