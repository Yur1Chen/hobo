# Hobo 待办

## 看图页：若自定义看图再出 bug，考虑换成成熟库

- 不推荐原版 `photo_view`（0.15.0，2024-04 后未更新，约 120 个 open issue；不支持双击放大到点击点、无鼠标滚轮，以后做 Windows 还得再换）。
- 候选 1：`viewfinder`（1.1.0，MIT，零运行时依赖）——缩放后边缘自动交还父 PageView 翻页、桌面鼠标/滚轮/键盘、拖拽关闭、缩略图条/页码/无障碍；待验证自定义浮层与 Hero 配合。
- 候选 2：`extended_image`（10.1.0，MIT，持续维护）——`ExtendedImageGesturePageView`、双击缩放、下拉关闭、Hero、自定义 `ImageProvider`；自带整套图片加载/缓存栈，接入成本更高。
- 换库前先判断 bug 落在「标准手势层」还是「长图自动 fitWidth + 1.6 倍加权平移 / Hero / 实况浮层」定制层；只在标准手势反复出问题时换。
- 换时保留 `ImageViewerRoute`、顶栏动作、长按/保存、底部微博卡片、实况浮层，只替换 `InteractiveViewer` + 手势/缩放层；先拿现有图片源做小原型，验证缩放后左右翻页、长截图滚到底、双击复原、Hero 进出、实况叠加、Windows 鼠标滚轮。

## 附近：接真实设备定位，删掉手动选城市

- 现状：「跟随设备定位」其实是写死的上海坐标（`feed_page.dart` 默认 `31.23, 121.47`，`NearbyPage` 默认 `31.2304, 121.4737`）；项目没有定位插件/权限，`AndroidManifest.xml` 没有 `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION`。
- 目标：Android 加原生 `hobo/location` 通道（沿用 `hobo/browser` / `hobo/media` 的方式，不引入新依赖），运行时申请定位权限，取当前位置传给 `repo.nearby(lat, lon)`。
- 同时清理：设置 → 浏览 →「附近城市」行、`NearbyCitiesPage`、`nearbyCities()`、`nearby_custom` / `nearby_place_*` 设置字段，以及 `NearbyPage` 顶部的城市选择按钮。
- 定位权限被拒或定位失败时给明确提示（引导去系统设置开权限），不再假装「跟随设备定位」；失败时是否退回默认坐标兜底待定。

## 锁定竖屏：删掉屏幕翻转

- 目标：App 固定竖屏，不再随屏幕旋转（信息流没有横屏跟随的必要）。
- 现状：`AndroidManifest.xml` 的 `MainActivity` 没有 `android:screenOrientation`，`configChanges` 里包含 `orientation|screenSize|smallestScreenSize`；`lib/ui/pages/video_page.dart` 全屏时会 `setPreferredOrientations([landscapeLeft, landscapeRight])`，退出全屏恢复为 `DeviceOrientation.values`。
- 做法：`MainActivity` 加 `android:screenOrientation="portrait"`（或启动时统一 `SystemChrome.setPreferredOrientations([portraitUp])`）；视频全屏的横屏是否保留、退出全屏后恢复到仅竖屏，待定。
- 同时检查平板双栏 / 侧栏在现代竖屏平板上的表现（锁定竖屏后不会再有横屏双栏）。
