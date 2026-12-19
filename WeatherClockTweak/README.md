# WeatherClock 越狱插件（Rootless）

点击左上角状态栏时间，弹出天气时钟卡片；设置面板里可开关秒级时钟、定位天气、天气预报、实时网速、开机时长，并选择预报天数（1 天 / 3 天）。作者：季伯腾。

## 一、先说清限制（重要）

- 本工程是 **Theos 原生 tweak 源码工程**。当前交付环境是 Linux x86_64，**没有 iOS SDK / Theos / clang / ldid**，因此**无法在这里直接编译出可装机的 `.deb` 二进制包**。
- 你需要在一台装好 **Theos 的 macOS**（或配置好 iOS 工具链的 Linux）上执行打包命令，产出 rootless 的 `arm64/arm64e` deb，再用 Sileo/Cydia 安装。

## 二、功能对照

| 需求 | 实现位置 |
|---|---|
| 点状态栏时间弹出 / 收起卡片 | `WeatherClock/Tweak.xm`（hook 状态栏时间视图点击） |
| 实时秒级时钟（开：HH:mm:ss；关：HH:mm） | `WeatherClock/WeatherClockView.m`，偏好 key `WCShowSeconds` |
| 定位天气（当前温度 / 高低温 / AQI / 定位） | `WeatherClock/WeatherManager.m` + 视图，key `WCShowWeather` |
| 天气预报开关 | key `WCShowForecast` |
| 预报天数 1 天 / 3 天 | key `WCForecastDays`，视图按天数渲染行 |
| 实时网速（上行 / 下行） | `WeatherClock/SpeedMonitor.m` 读 `/proc/net/dev` 计算，key `WCShowSpeed` |
| 开机时长（本次开机运行时间） | 视图内 `sysctl(KERN_BOOTTIME)` 计算，key `WCShowUptime` |
| 设置面板开关与选项 | `WeatherClock/Preferences/Root.plist` |

## 三、编译出包（在 Theos 环境执行）

1. 安装 Theos 并配置好 iOS SDK（macOS 推荐）。
2. 把整个 `WeatherClockTweak` 目录放到 Theos 工程区。
3. 执行：

```bash
cd WeatherClockTweak
make package THEOS_PACKAGE_SCHEME=rootless
```

4. 产物（rootless deb）在工程 `packages/` 目录，或 Theos 的 `$(THEOS_PACKAGE_DIR)` 下。
5. 把 deb 传到越狱设备，用 Sileo/Cydia 安装，注销 SpringBoard 后生效。

## 三·补、无 Mac：GitHub Actions 自动打包

没有 macOS 本机时，可用 GitHub 免费的 macOS 托管 runner 跑 Theos 打包（仓库已带 `.github/workflows/build.yml`）：

1. 注册 GitHub 账号，新建一个仓库（公开或私有均可）。
2. 把本工程所有文件上传到仓库（保留目录结构，`.github/workflows/build.yml` 路径不变）。
3. 仓库顶部 **Actions** 标签页 → 选 **Build Rootless Deb** → **Run workflow**。
4. 构建完成后，在该次运行页面下载 artifact `WeatherClock-rootless-deb`，里面就是 rootless deb。
5. 把 deb 传手机用 Sileo/Cydia 安装，注销 SpringBoard。

> 说明：arm64e 新 ABI 只能在 macOS 工具链编译；Actions 的 macOS runner 自带 Xcode SDK，可正常链接与签名。Linux 容器（含本云端环境）编不出可装机的 iOS dylib。

## 四、安装后的使用

- 点状态栏左上角时间 → 弹出卡片；再点一次 → 收起。
- 进入系统「设置」→ 找到 **WeatherClock**：
  - 实时秒级时钟
  - 定位天气
  - 天气预报
  - 预报天数：1 天 / 3 天
  - 实时网速
  - 开机时长

## 五、需要按真机 iOS 版本对接 / 适配的两处

### 1. 天气数据接口（必须核对）

iOS 没有公开的系统天气 API；越狱插件通常调用私有 `Weather.framework`，而私有类/方法随系统版本变化较大。
- `WeatherManager.m` 里的 `fetchSystemWeatherForLocation:completion:` 目前是**骨架 + 占位数据**。
- 对接方式二选一：
  - **私有框架**：按你设备的 iOS 版本核对 `Weather.framework` 中实际可用的类（如 `WFLocation` / `WFWeatherService` / `WFCurrentConditions` 等），在该方法内取数并回填 `WCCurrentCondition`。
  - **WeatherKit**：需在 entitlements 开启 `com.apple.developer.weatherkit`，把方法体替换为 WeatherKit 异步请求。

### 2. 状态栏时间视图类名

`tweak.xm` 中 hook 的是 `SBStatusBarTimeItemView`（iOS 13+ 常见）。若你的系统版本类名不同，需用运行时头文件确认后替换 hook 类名；若点击被手势识别拦截，可改为 hook 对应手势的识别方法。

## 六、说明与预留

- 网速通过读取 `/proc/net/dev` 各非回环接口字节差计算，单位自适应 B/s、KB/s、MB/s。
- 开机时长通过 `sysctl(KERN_BOOTTIME)` 取开机时间戳，换算为天 / 时 / 分。
- 天气状况词在视图层做了英文→中文兜底映射；AQI 等级文案需在对接天气接口时回填中文。

## 七、文件结构

```
WeatherClockTweak/
├── Makefile                          # 构建配置（rootless、arm64/arm64e）
├── control                           # deb 控制信息
├── WeatherClock/
│   ├── Tweak.xm                      # 注入入口：点击弹出/收起、偏好监听
│   ├── WeatherClockView.h/.m         # 卡片视图与布局、显隐逻辑
│   ├── WeatherManager.h/.m           # 定位 + 天气取数封装
│   ├── WeatherClockPrefs.h/.m        # 偏好读写工具与 key 常量
│   ├── SpeedMonitor.h/.m             # 实时网速监控
│   └── Preferences/
│       └── Root.plist                # 设置面板
└── layout/var/jb/Library/PreferenceBundles/WeatherClock.bundle/
    └── Root.plist                    # rootless 安装落点
```

## 八、架构与前缀说明

- `Makefile`：`ARCHS = arm64 arm64e`，`THEOS_PACKAGE_SCHEME = rootless`。
- `control`：`Architecture: arm64`（rootless 现代设备通用；若你的越狱要求 arm64e 标识，按越狱文档调整该字段）。
- rootless 安装前缀为 `/var/jb`，偏好 bundle 落点见 `layout/` 目录。

## 九、RootHide（隐藏根）适配说明

- 若设备为 RootHide 越狱（jbroot 为随机名目录，如 `/var/containers/Bundle/Application/.jbroot-<UUID>`）：**deb 内路径仍写 `/var/jb/...`，不要写死 UUID 目录名**，安装时由越狱的 `.jbroot` 软链自动映射。
- 工程已带 `WeatherClock/WeatherClock.entitlements`（含 `platform-application`），供 dylib 签名用，避免访问定位 / 私有框架 / 网络时被沙箱拦截。
- 所有依赖库必须是 rootless / roothide 版本，不可混用 rootful 库。
