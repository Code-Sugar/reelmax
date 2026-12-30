# Reel Max · Flutter

## 连接独立 Java 后端

当前入口默认使用 [SkitApi](lib/src/api.dart)，通过 HTTP 访问服务。下文关于本地账号、验证码和支付的说明适用于演示模式。前端工程不包含 Java 服务或数据库，未传 `API_BASE_URL` 时仍使用项目原有服务地址。

先单独启动后端，再在本目录执行以下命令运行 Web 版。

```powershell
flutter pub get
flutter run -d chrome --dart-define=API_BASE_URL=http://127.0.0.1:8080/skit-planet/
```

Android 调试版可通过 USB 或模拟器连接本机服务。调试配置允许访问回环地址，发布版网络策略保持不变。

```powershell
adb reverse tcp:8080 tcp:8080
flutter run -d <设备ID> --dart-define=API_BASE_URL=http://127.0.0.1:8080/skit-planet/
```

后端启动后可执行 `flutter test tool/backend_smoke_test.dart` 验证真实接口。测试只连接本机，使用临时账号检查首页素材、解锁、余额、播放、分享并注销测试账号。其他端口可加 `--dart-define=BACKEND_PORT=端口号`。

## 原型说明

根据[原型网站](https://reel-max-mobile-prototype.ryan91james9008.chatgpt.site/)的公开 CSS、交互脚本和原始资源实现。
全部页面为 Flutter 组件，支持 Android、iOS 和 Web。

## 运行

环境：Flutter 3.35.7 / Dart 3.9.2 或兼容版本。

访问返回加密响应的服务时，在项目根目录创建已被 Git 忽略的 `.env.reelmax.json`，填入服务提供的 `API_RESPONSE_KEY` 和 `API_RESPONSE_IV` 两个字符串字段，按 UTF-8 编码后各为 16 字节。明文 JSON 接口无需这两个参数。

- Android Debug 直接使用 `flutter run`。修改配置后请重新运行命令，热重启会沿用已安装包的配置。
- Android 和 iOS 的 Profile / Release 构建自动读取上述两个字段。默认服务缺少配置、字段不全或长度不正确时，构建会失败。CI 可以提供同名文件，或显式传入一对响应参数覆盖本地配置。
- 单独指定 `API_BASE_URL` 会跳过本地配置，适用于明文接口。自定义加密服务还需显式传入两个响应参数。Web 和 iOS Debug 仍使用 `--dart-define-from-file=.env.reelmax.json`。

正式包不会附带本地 JSON 文件，但编入客户端的值可以被提取。请勿公开配置文件或把服务端私钥放入客户端。

```sh
flutter pub get
flutter run -d chrome --dart-define-from-file=.env.reelmax.json
# Android：先连接设备，flutter devices 查看设备 ID
flutter run -d emulator-5554
flutter build apk --release
flutter build appbundle --release
# macOS
flutter build ipa --release
```

## 已实现

- 启动页：深色灰绿光晕、玻璃播放标识与 Reel Max 字标，约 1.1 秒入场后淡入首页；预加载首张封面，资源失败或超时仍可进入，不在返回应用或切换标签时重播。Android 原生启动画面采用同色底和同款标识。
- Today：视频背景、三种筛选、Next 卡片放大切换、向右收起、全屏跟手上下切换作品（Next 展开时也可滑动）。
- 分类：历史、类型标签、重叠推荐海报、热门、横滑影院卡片。
- List：History / Collect、观看进度、编辑移除、左滑显示 Delete、空列表。
- Search：实时筛选、清空搜索、趋势列表，点击结果进入对应详情。
- 个人中心：第四个底栏入口，游客／登录状态、会员卡、金币余额、充值、订单记录与详情、金币流水、退出登录；搜索移至首页和个人中心顶部。
- 登录：邮箱登录、注册、找回密码与演示验证码重设、Google／Facebook 示例账号登录，包含表单校验和密码显隐。
- 商店与支付：月度／年度会员、四档金币包、结算方式选择、购买成功页；购买后联动余额、订单、金币流水及会员剧集权限。
- 应用语言：中文／英文即时切换，覆盖新增页面与原有主要菜单；剧名和演示内容保留原文。
- 详情：按所选剧目显示标题、封面和简介，固定演员与推荐内容、03–05 选集入口，点赞状态按剧目保存，支持 Trailer、返回按钮和系统返回；不支持拖拽关闭。
- 播放器：本地视频、暂停、全屏跟手上下切集、短拖回弹、播完下一集、进度拖动、点赞和黄色收藏反馈；剧集面板显示 1–20 集（前 5 集可选），清晰度可选 720p／1080p／2K／4K。
- 原版 56 个资源本地化；Commissioner 可变字体、SVG 图标、玻璃模糊、渐变和过渡动画。
- 玻璃按控件单独调校：内高光、内阴影、背景色彩滤镜、底栏局部反射，外阴影不污染透明表面。
- 各页顶部统一适配系统安全区，首行距状态栏下缘 12px；页面进入／返回为 320／240ms，标签切换为 280ms。

日常操作通过画面、选中状态和列表变化反馈，不弹底部气泡。邮箱、密码校验和剧集未解锁等必要说明保留。演示数据与状态不需要后端。

在线剧目评分需登录。选中 1–5 星并保存后，客户端向 `skit/v2/score` 提交作品 ID 和星级，成功后重新获取详情中的综合评分。个人星级不在本地缓存。
剧目卡片已按后续需求改为进入详情，覆盖首页、分类、列表和搜索。
详情暂用固定演示简介、演员和推荐海报填充下方内容；选集播放现有三段本地演示素材。
播放器前 5 集免费可选，第 6–20 集默认锁定，演示订阅生效后全部可选；20 集复用三段演示视频。清晰度暂保存选择并更新按钮，不切换视频源，1080p 图标单行自适应缩放。面板关闭后保留进度与播放／暂停状态。

## 账号与支付演示范围

- 按用户确认，本次为完整本地演示流程，不连接邮箱、Google／Facebook OAuth 或支付服务；所有美元价格均为演示价格，不扣款。
- 新注册账号赠送 100 金币；邮箱登录和社交示例账号初始有 120 金币及示例记录，便于预览页面。购买金币及赠送部分分别写入流水。
- 找回密码使用界面明确展示的演示验证码 `123456`，只演示校验与完成状态；不会发送邮件，不保存或验证账号密码。
- 账号、余额、订单、会员和语言保存在当前进程内存中；退出后重新登录同一邮箱可恢复本次运行的数据，不同邮箱数据隔离，重启应用后重置。不保存密码、OAuth 令牌或支付凭据。
- 后续接真实服务时需替换账号状态与购买实现，并接入服务端订单验证、持久化和真实会员权益。
具体尺寸、交互映射和验证限制见 [反推记录](reference/IMPLEMENTATION.md)。

## 验证与构建

```sh
flutter analyze
flutter test
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/app_test.dart -d emulator-5554
flutter build web --release --no-web-resources-cdn
flutter build apk --debug --split-per-abi
```

Widget 测试截图输出至 `build/verification/`；集成测试输出 `android-*.png`。
Widget 截图用原视频的固定帧替换平台纹理，Android 集成测试使用真实视频解码。
手机 APK 位于 `build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk`；
x86 模拟器使用同目录的 `app-x86_64-debug.apk`，Web 构建位于 `build/web/`。
当前模拟器运行通用包时发生 ARM 转译崩溃，因此分别提供手机 ARM64 包和模拟器 x86_64 包。
iOS 工程已生成，需在 macOS / Xcode 环境编译验证。

当前根据源码精确参数进行还原，尚未完成原型与 Flutter 的浏览器逐像素比对；不同平台的文字抗锯齿、玻璃滤镜和系统安全区可能存在差异。
