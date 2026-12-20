# WeatherClock —— 越狱 tweak（rootless / roothide 双方案）
# 本机：make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
#       make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0

# SpringBoard / 设置 App 都是 arm64e 进程，dylib 与面板二进制都必须带 arm64e 切片
ARCHS = arm64 arm64e
# 目标系统 iOS 15.0–17.3.1：SDK 名沿用 16.0（CI 会把 runner 自带的最新 SDK
# 同时软链成 iPhoneOS16.0.sdk），部署版本 15.0 以覆盖全系列
TARGET = iphone:clang:16.0:15.0

include $(THEOS)/makefiles/common.mk

# ---- tweak 实例：注入 SpringBoard ----
TWEAK_NAME = WeatherClock

WeatherClock_FILES = \
	WeatherClock/Tweak.m \
	WeatherClock/WeatherClockView.m \
	WeatherClock/WCWeatherFXView.m \
	WeatherClock/WeatherManager.m \
	WeatherClock/WCWeatherKitClient.m \
	WeatherClock/WeatherClockPrefs.m \
	WeatherClock/SpeedMonitor.m \
	WeatherClock/BatteryInfo.m \
	WeatherClock/NowPlaying.m \
	WeatherClock/RainAlert.m \
	WeatherClock/DeviceStatus.m

# Security.framework：自建 ES256 密钥兜底路径需要（SecKeyCreateWithData / SecKeyCreateSignature）
WeatherClock_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore IOKit CoreLocation SystemConfiguration Security
WeatherClock_LIBRARIES = sqlite3
WeatherClock_LDFLAGS = -Wl,-fixup_chains
WeatherClock_CFLAGS = -fobjc-arc -fno-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations -Wno-unused-function

# ---- tweak 实例：注入「天气」App，借它的定位授权同步一次精确坐标 ----
# SpringBoard 侧拿不到定位权限（系统不给系统进程弹权限框），只能退到 IP 级；
# 天气 App 有授权，把它的定位写进同一偏好域，SB 侧读到就能精确到区县。
TWEAK_NAME = WeatherClockWeatherBridge
WeatherClockWeatherBridge_FILES = WeatherClock/WCWeatherBridge.m
WeatherClockWeatherBridge_FRAMEWORKS = Foundation CoreLocation
WeatherClockWeatherBridge_CFLAGS = -fobjc-arc -fno-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations
WeatherClockWeatherBridge_LDFLAGS = -Wl,-fixup_chains
include $(THEOS_MAKE_PATH)/tweak.mk

# ---- preference bundle 实例：设置面板控制器二进制 ----
BUNDLE_NAME = WeatherClockPrefs
WeatherClockPrefs_FILES = WeatherClock/WeatherClockPrefListController.m WeatherClock/WCRowOrderController.m WeatherClock/WCCityListController.m WeatherClock/WCCardDragController.m
WeatherClockPrefs_INSTALL_PATH = /Library/PreferenceBundles
WeatherClockPrefs_BUNDLE_RESOURCE_FILES = Resources/SponsorQR.png
WeatherClockPrefs_FRAMEWORKS = UIKit
WeatherClockPrefs_CFLAGS = -IWeatherClock/Headers
# PSListController 由系统 Preferences 框架在运行时提供，链接期动态查找放行
WeatherClockPrefs_LDFLAGS = -undefined dynamic_lookup
WeatherClockPrefs_CODESIGN_FLAGS = -SWeatherClock/WeatherClock.entitlements

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

# 打包后把生成的 deb 复制到工程 packages/ 目录
after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"