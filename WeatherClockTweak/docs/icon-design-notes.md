# 季伯 时间卡片 图标 v1

三张 iOS AppIcon 方图，一套几何三种尺寸适配。

| 文件 | 尺寸 | 说明 |
|---|---|---|
| TimeCardIcon.png | 29×29 | 1x。环/针加粗 1.9×（90/74），去掉投影，避免小图像素糊成一坨 |
| TimeCardIcon@2x.png | 58×58 | 2x。环 80、针 70，卡内投影 0.32 |
| TimeCardIcon@3x.png | 87×87 | 3x。环 62、针 56，卡内投影 0.32 |

## 设计
- 圆角方底：紫渐变 `#6E5BFF → #4B34E0(#2A1A9E)`，圆角 228/1024（≈22.3%），四角 alpha=0 真透明圆角
- 白色时间卡片：`#F5F8FF`，带深紫投影
- 时钟环：深墨蓝 `#1B2450`
- 指针：橙 `#FF8A22`（时针 0.63R / 分针 0.55R，圆头）
- 圆心：深墨蓝圆点

## 规格
- 格式 PNG，RGBA（8bit/通道），sRGB
- 圆角外为全透明，可直接用于 iOS `AppIcon.appiconset` 或 PreferenceLoader 图标位
- 也可直接替换 `Resources/TimeCardIcon.png / @2x / @3x`

## 重新生成
```sh
python3 gen-icon.py      # 纯路径 SVG → rsvg-convert 精确渲染，无字体依赖
```

## 校验
见 `SHA256SUMS.txt`。

```
d44a22d198f3361c076ab95934fb0912c7fecae83d12f3394a120998f010fb15  TimeCardIcon.png
5b3fe68b5795442bb9381c57bcbb2103360f676b222e61816d6125f8c0a4e1bc  TimeCardIcon@2x.png
da8921560ccc3623d95dcfde39b2ba400ef8edd2c6133f54dafdeea7de32ddac  TimeCardIcon@3x.png
```