# 上游移植台账

上游：`ashshay/hobo`（remote `upstream`） · 本地开发：`dev`（remote `origin` = `Yur1Chen/hobo`）

## 固定规则

### 分支

- `main`：只做上游镜像，只 fast-forward 到 `upstream/main`，不提交本地改动。
- `dev`：唯一开发/集成分支，本地所有改动都在这里（必要时可临时开 `topic/*`，验完回 `dev`）。
- **不把 `upstream/main` 整支 merge 进 `dev`**：上游发布常是单提交大 diff，本地 UI 已大幅重写，按功能/文件逐项移植。

### 上游更新处理顺序

1. `git fetch upstream --tags`；把本地 `main` fast-forward 到 `upstream/main`。
2. 读 `git log --oneline <上次基线>..upstream/main` 与 release notes，列出全部改动项。
3. 分诊（记入本文件）：
   - **P0 bugfix / 微博接口兼容**：优先移植。
   - **修在 UI 层的 bugfix**：只移植数据/逻辑，界面按本地现有重构适配，不恢复上游旧 UI。
   - **上游纯 UX / 交互改版**：默认不跟，记原因。
   - **新功能**：除非用户明确要求，否则不做，记原因。
4. 按项移植（同一文件有本地改动时逐 hunk 对照），同步补/改测试；不顺带重构无关代码。
5. 验证：`flutter analyze --no-fatal-infos`、相关定向 `flutter test`、全量 `flutter test`；涉及原生打包时跑 Android 单测（如 `MotionPhotoPackerTest`）并在真机/模拟器验证保存结果。
6. 更新本文件：状态、移植内容、跳过项及理由、验证结果、遗留问题。
7. 发版时才统一改版本号（`pubspec.yaml`、`lib/data/app_version.dart`、`README.md`）；1.0.1 起后续发版记得带 `+N` 构建号，否则 Android versionCode 会一直是 1。

## 当前状态

- 上次合入上游基线：`fd04ec7`（v1.19.3 之后的文档提交，`merge-base(dev, upstream/main)`）
- 最新上游：`1416edc` = **v1.19.4**（2026-12-15，单提交 45 文件）
- `dev` 当前版本号：`1.0.1`（Mambo 1.0.1，无构建号；包名 `com.mambo.app`）
- v1.19.4 对照 P0 清单已完成：**① Live 图保存、② 同城接口与首屏、③ 人机验证、④ 视频异常兜底（部分，probeVideoUrl/story/addVideo 去重暂缓）、⑤ 评论按时间排序楼中楼、⑥ 信息流/特别关注/博主主页分页（数据层）、⑦ 多账号 WebView Cookie 同步、⑧ 草稿箱、⑨ 其他接口修复**；纯 UX 与头衔标识按决策不做；发版收尾待发布时处理。
- 2026-12-17 CR 复核后修复：远端特别关注最后页不再截断；`Set-Cookie` 回收绑定发起请求的 cookie、缺 `SUB` 不回写账号表；`persistDraftImages` 与孤立图清理同一队列串行；草稿图片保存失败不覆盖原草稿并留在发布页；另修视频刷新档位兜底、登录取消重复 pop、楼中楼双源失败误吞。新增合并/ Cookie 守卫/草稿队列回归测试，全量测试 451 通过；debug 包已覆盖安装到 MuMu（127.0.0.1:7555）并正常启动。

## 决策记录

- 2026-12-17：本地在 1.19.3 后对信息流/详情/评论/看图页等做了大幅 UX 重构；上游 v1.19.4 中的**纯 UX 改动不跟**（底栏单击/胶囊再点回顶、深刷平滑回顶动画、双击回顶再刷新药丸、首页「附近」城市切换卡片等）。
- 2026-12-17：**铁粉/金粉/钻粉头衔标识不做**（新增头衔解析、`FanBadgeChip` 及评论/楼中楼/通知/卡片展示全部跳过）。
- 2026-12-17：**视频只补强异常兜底，不整体跟上游**：保留本地网络选档（移动网络默认低档）、1.2s 首开预加载、多视频连播/全屏/保存 UI；`probeVideoUrl` 2 字节预检、`story` 卡片解析与 `addVideo` 全清晰度去重暂缓。
- 2026-12-17：正式改名 **Mambo**，Android 包名由 `com.hobo.app` 改为 `com.mambo.app`，版本号重置为 `1.0.1`（无构建号）。

## 上游版本记录

### v1.19.4（`1416edc`）— 状态：P0 清单已完成（2026-12-17），暂缓/跳过项见下

#### P0：bugfix / 微博接口（按建议动手顺序）

| 顺序 | 项目 | 状态 | 本地现状 / 范围 |
| --- | --- | --- | --- |
| 1 | Live 图保存（#9） | 已移植（2026-12-17，验证通过） | `MotionPhotoPacker.kt` 替换为上游 1416edc 版本（与上游 blob 一致）；新增 `MotionPhotoPackerTest.kt` 与 `build.gradle.kts` JUnit 4.13.2 依赖；未动本地保存 UI。验证：`:app:testDebugUnitTest --tests com.mambo.app.MotionPhotoPackerTest` 5/5 通过 |
| 2 | 同城接口与首屏 | 已移植（2026-12-17，验证通过） | `Api.url` 保留并合并 base query（`containerid` 不再丢）；`Repo.parseNearbyCursor` + `p=<页码>|raw` 游标、页码参数、page>1 跳过旧缓存；`NearbyPage` 首帧 `setState`/释放旧 controller/城市选中高亮；顶部「切换城市」卡片等纯 UX 未跟。新增 `test/nearby_fixes_test.dart`（3/3）。验证：定向测试通过；`flutter analyze lib test` 无 error/warning（仅既有 info）；全量测试 420 通过，仅既有 `comment_pics_render_test` 缺本地样本失败 |
| 3 | 人机验证（#11） | 已移植（2026-12-17，验证通过） | `VerificationRequired` 增 `captchaId/validateType/verifyUrl/hasCaptchaId` 并解析 `extra/data.extra/captcha_id/validate_type/btn.url/url`；`follow(verification:)` 合并凭据并补 `_spr`；`captcha_dialog.dart` 换为官方 `validate-loader` 内嵌 WebView（易盾/极验脚本回退、当前账号 cookie、15s 超时/重试、网页验证兜底，返回 `HoboVerificationResult`）；`profile_page._toggleFollow` 走新流程并支持网页完成回源同步；`openWeb` 返回 `Future<void>`；旧 `captchaImage` 方法与上游一样保留未删。验证：`test/follow_verification_test.dart` 9/9；`flutter analyze lib test` 无 error/warning（仅既有 info）；全量测试 423 通过，仅既有 `comment_pics_render_test` 缺样本失败 |
| 4 | 视频回源与下载 | 部分移植（2026-12-17，核心兜底已验证；`probeVideoUrl`/story/`addVideo` 去重暂缓） | 已补：`Api.downloadToFile(userAgent:)`；`Repo.desktopDetail` 解包 `data`+XSRF 预热重试+桌面 cookie；新增 `Repo.refreshStatusForVideo` 双源新鲜度校验；`video_page` 新增 `shouldRefreshVideoBeforePlayback`/`matchQualityAfterRefresh`/`_initEpoch`、15s 初始化超时、全过期与失败/切清晰度回源刷新（保持所选档位）、`_save` 过期预刷新+403/404/410 回源多档重试、`isDirectVideoMediaUrl` 拒图片/字幕后缀并支持 `hevc_/flv_`；`MediaSaver.saveVideo` 4 组 Referer×UA×Cookie 重试+容器头校验；`video_actions` 预刷新/失败回源重试；`_pickDefaultPlayback` <720p 也优先 H.264。未跟：`probeVideoUrl`、story 解析、`addVideo` 全清晰度去重。新增 `test/video_robustness_test.dart`（5/5）。验证：定向测试（新测+group/multi video+nearby）30/30；analyze 无 error/warning（仅既有 info）；全量 428 通过，仅既有 `comment_pics_render_test` 缺样本失败 |
| 5 | 评论按时间排序楼中楼 | 已移植（2026-12-17，验证通过；只改数据/翻页逻辑，未改评论 UI） | `models.dart`：`Comment.from` 支持 `reply_comment`/`rootid` 直回顶层去重/`reply_text` 兜底/`replyCount=max(total,replies)`，新增 `parseBuildCommentsPage`（`max_id_str/max_id`、`cursorPrefix`、depth total），`User.from`/`_parseStatus` 补 `idstr` 回退；`repo.dart`：时间排序首屏/游标优先桌面 `buildComments?flow=1`（XSRF 预热重试/访客/旧页码回退 `_legacyTimeComments`），`commentReplies` 增 `uid`、`desktop:` 游标与首屏空/失败回退 `fetch_level=1`；`detail_page`/`replies_page` 仅补游标、请求序号防旧结果、预览上限 6、`replyCount` 不回退（无布局/样式/文案改动）。新增 `test/comment_replies_time_test.dart`（4/4），更新 `detail_engagement_test.dart` 假 Repo 签名。验证：定向 53/53；analyze 无 error/warning（仅既有 info）；全量 432 通过，仅既有 `comment_pics_render_test` 缺样本失败 |
| 6 | 信息流/特别关注/博主主页分页 | 已移植（2026-12-17，验证通过；仅数据层，未改信息流/主页 UI） | 本地已有 `localFollows` 按人游标/并发追赶、`groupFeed`、基础 `parseCards`；本次补：`parseCards` 递归嵌套 `card_group`/按 id 去重/`page:N` 兜底游标/`allowPromotedUid`，`statusesOf`/`_shouldSkipPromoted` 保留博主本人推广博；`parseDesktopUserStatuses` 与 `parseDesktopUserCursor`；`container` 支持 `page:N`/`allowPromotedUid`；`localFollows` 接入 `_userSetFeed/_pullUsersBatch`（带 `type=uid/value=uid`、`allowPromotedUid`、到底返回 null 游标，保留原并发追赶逻辑）；`groupFeed` 兼容 `data.statuses` 与 `max_id_str/data.*` 游标、桌面 cookie fallback；`special()` 增 `SpecialFeedCursor`/官方分组时间线优先/远端+本机合并/名单最多 10 页；`_byUsers` 少量走 `users:` 游标、大量走 `friends:` 扫描游标；`userStatuses` 登录态优先桌面 `mymblog` + `desktop:<page>:<since_id>`、移动端回退带 `type/value/allowPromotedUid`；`_desktopCookieOrFallback`。新增 `test/special_profile_feed_test.dart`（7/7）。验证：定向测试 41/41；analyze 无 error/warning（仅既有 info）；全量 439 通过，仅既有 `comment_pics_render_test` 缺样本失败 |
| 7 | 多账号 WebView Cookie 同步（#18） | 已移植（2026-12-17，验证通过） | `Account` 新增多域 `cookies` 与 `copyWith`；`Store.saveSession` 空表回退 seed，`updateCookies` 保留非空 header 并同步 `updateAccountCookies` 回写账号表，`accounts/saveAccount` 读写 cookies 表、补公开 `flushWrites()` 支持测试等待；`Repo.loginWithCookie/updateSession/switchAccount/logout/enterLocalMode` 补齐多域 cookie 持久化、WebView 注入/清理（删除重复 saveSession）；`CookieVault.plant` 改走独立原生 `plant` 不清空；`LoginPage` 同步上游（添加账号前清旧 WebView、取消/返回恢复原账号、PopScope、addAccount 隐藏纯本地按钮、已登录取消不误开 localMode）；Android `MainActivity` 的 `inject` 改异步清空后写入、`clear` 等回调完成、新增 `plant`/`cookieTargetUrl`/`formatCookieLine`；Manifest 增备份属性与 `backup_rules.xml`/`data_extraction_rules.xml` 排除 session/accounts/visitor。带上游 `test/multi_account_sync_test.dart`（4/4）。验证：定向 5/5（含 login_page_layout）；analyze 无 error/warning（仅既有 info）；全量 443 通过，仅既有 `comment_pics_render_test` 缺样本失败；Gradle `compileDebugKotlin/processDebugResources/processDebugMainManifest` 构建成功 |
| 8 | 草稿箱（#19） | 已移植（2026-12-17，验证通过） | `Draft` 新增 `images`；`Store` 新增 `draft_images/` 持久化 `persistDraftImages`、`addDraft(text, images:, replaceTime:)` 返回 `bool`、纯图片/空草稿判断、草稿时间单调去重、`_pruneOrphanDraftImages` 清理孤立图；写盘 `_write/flush` 参数、先 rename 失败再删旧重试、session/accounts/drafts/favorites 关键写入 `flush:true`（保留本地异步版本化写入）；`ComposePage` 从上游同步：草稿图片恢复/失效提示、未改动草稿直接退出、按 `draftTime` 精确删除来源草稿（不再 `removeDraft(0)`）、保存失败/空草稿不误报；`routes.openCompose` 透传 `initialImages/draftTime`；`DraftsPage` 展示图片缩略图/图片草稿文案/时间/图片数，返回后刷新；账号页本地模式副标题补 `!repo.hasSession()` 条件。带上游 `test/drafts_lifecycle_test.dart`（2/2）。验证：定向 6/6（含 multi_account）；analyze 无 error/warning（8 条既有 info）；全量 445 通过，仅既有 `comment_pics_render_test` 缺样本失败 |
| 9 | 其他接口修复 | 已移植（2026-12-17，验证通过） | `uploadImage`：HTTP 403/`100006`/非法请求时刷新 st 重试，`pic_id` 为空且 msg 含 st/CSRF 时二次刷新 st 重试，失败异常带 `errno`；`uploadChatImage` 同样补 HTTP CSRF 重试与 msg 含 st 重试并走 `send(token)`；`Api.upload` 按 `mime` 设置 `MultipartFile.contentType`（非法 mime 回退 null）；`routes.openWeb` 返回 `Future<void>` 已随 ③ 完成。验证：analyze 无 error/warning（8 条既有 info）；全量 445 通过，仅既有 `comment_pics_render_test` 缺样本失败（上传路径依赖登录态网络，无新增单测） |

#### 明确不做（v1.19.4 内跳过项）

- 铁粉/金粉/钻粉头衔标识：模型解析、`FanBadgeChip`、评论/楼中楼/通知/正文卡片渲染（用户明确不要）。
- 上游纯 UX：底栏单击回顶、`HoboCapsule.onReselected`、深刷跳过离屏回顶、`HoboRefresh.refreshing` 外部刷新药丸、首页附近城市切换卡片/签名刷新与专属空态。
- 发布收尾（版本 `1.19.4+33`、`docs/release-notes-v1.19.4.md`、README）暂缓，随本地实际发版处理。

#### 测试资产

- 上游新增/更新的测试：`MotionPhotoPackerTest.kt`、`comment_replies_and_fan_badge_test.dart`、`drafts_lifecycle_test.dart`、`follow_verification_test.dart`、`multi_account_sync_test.dart`、`nearby_and_video_fixes_test.dart`、`special_and_profile_feed_test.dart`。
- 移植对应模块时按需带入或改写为本地等价测试；头衔相关断言随功能一起跳过。
