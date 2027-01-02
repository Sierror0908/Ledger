# 构建 Ledger

使用 Flutter 3.50.4、JDK 17、Android SDK 36、NDK 28.2.13676358 和 Python 3.12。首次构建需联网下载依赖。先配置好 Flutter 的 Android 工具链。

```sh
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub --target-platform android-arm64
cd ..
pwsh -NoProfile -File app/mobile.ps1 schedule -Offline
pwsh -NoProfile -File app/mobile.ps1 lint -Offline
python -B tools/test_ledger_mcp.py
python -B tools/test_ledger_phone.py
```

首次构建后可运行上面的 Android Release Lint。若依赖尚未缓存，去掉 `-Offline`。Windows 上脚本只对 Flutter 生成的 SDK 路径转义盘符冒号，不屏蔽检查项。

本地构建使用测试签名和应用 ID `dev.sierror.ledger`。签名发行版使用 `dev.sierror.ledger.stable`。标准构建产物为 `app/build/app/outputs/flutter-apk/app-release.apk`。

## 开发版

本机试用可以在仓库根目录运行 `pwsh -NoProfile -File app/mobile.ps1 preview -Architecture android-arm64`。它使用正常记账入口、测试签名和独立的 `dev.sierror.ledger.probe` 包名，与正式版分开存储。性能脚本 `probe` 与它共用包名，安装前核对设备、签名和版本，不要卸载已有应用来解决签名或降级冲突。体验包只供本机验收。

GitHub 预发布使用形如 `v1.1.3-dev.1` 的标签，安装包名为 `Ledger-1.1.3-dev.1.apk`。保持发布签名和应用 ID 不变，每次分发都要增加 Android 构建号。正式版排在同一版本的所有开发版之后。更换更新渠道不会修改账本或自动授权联网。自定义仓库仅检查发布信息，安装包在浏览器中获取。

常规构建不注册支付通知和无障碍服务。仅在独立的实验环境给 Flutter 构建、测试和支付截图工具传入 `--dart-define=LEDGER_PAYMENT_CAPTURE=true`，使用虚构回执验证。

## 旧账兼容

在仓库根目录运行 `python -B tools/check_legacy_books.py`。需要 Python 3.12、Dart SDK、本地标签 v1.0.0、v1.0.1、v1.1.0、v1.1.1、v1.1.2 和 1.0.2 的基准提交 `9281016`。脚本使用各版示例账本的原始导出代码，再由当前版本导入、保存、冷启动并重新导出，比较余额、账户标识、流水方向、金额、周期及所有导出字段，同时核对文件选择器收到的 JSON 字节。仅在信任本地历史代码时运行。

## 页面检查

在 `app` 目录运行 `flutter test --no-pub tool/layout_review.dart`。默认使用内存中的示例账本，按 360 × 780 深色、390 × 844 浅色依次打开主要页面和帮助面板。无需接手机或配置 API。

要保存截图，指定有权在本机使用的中文字体。以下命令中的路径请替换为本机文件。

```sh
flutter test --no-pub --concurrency=1 --dart-define=LEDGER_REVIEW_ALL=true --dart-define=LEDGER_REVIEW_FONT=/path/to/font.ttf tool/layout_review.dart
```

- `LEDGER_REVIEW_REDMI=true` 改用 1280 × 2772、520 dpi、标准字号的深浅色两组布局。配合本地字体可导出原尺寸界面图。可用 `--plain-name "使用引导"` 逐步检查引导。
- `LEDGER_REVIEW_ALL=true` 运行 8 种屏幕与字号组合，覆盖 320 dp 窄屏、200% 字号和 600 dp 宽屏。
- `LEDGER_REVIEW_HIDDEN=true` 隐藏金额，`LEDGER_REVIEW_ENGLISH=true` 切换英文。可用 `--plain-name "全部设置"` 限定入口。
- 截图保存在 `app/build/layout-review/`。仅供检查布局和阅读顺序。系统权限、真实键盘及动效需另做设备验证。

在 `app` 目录检查主要页面和助手。助手使用模拟响应，截图用 Pillow 整理。

```sh
flutter test --no-pub --concurrency=2 --dart-define=LEDGER_REVIEW_FONT=/path/to/font.ttf --dart-define=LEDGER_REVIEW_REDMI=true --dart-define=LEDGER_REVIEW_DIR=build/review/app --dart-define=LEDGER_ASSISTANT_REVIEW_DIR=build/review/chat --dart-define=LEDGER_REVIEW_TARGETS=true tool/layout_review.dart tool/assistant_review_test.dart
python -B ../tools/review_sheets.py build/review
```

支付核对单独验证。运行 `flutter test --no-pub --dart-define=LEDGER_PAYMENT_CAPTURE=true --dart-define=LEDGER_REVIEW_FONT=/path/to/font.ttf --dart-define=LEDGER_REVIEW_DIR=build/review/payment tool/payment_review.dart` 后重新生成拼图。测试只使用内存账本和模拟授权。

打开 `build/review/sheets/index.html`，按组看拼图，点缩略图查原图。同名 JSON 记录手势控件的边界和中心、右、左、下、上五点命中情况。被弹窗挡住的底页和堆叠卡片也会被记录，需结合原图判断。优先检查正常字号的留白、文案、操作顺序与返回路径，再看窄屏和大字号。命中检查不会实际触发每个按钮。

## 截图识别

Android 从 Maven Central 获取 ONNX Runtime 1.24.3。PP-OCRv6 tiny 的检测和识别模型已放在 [assets/ocr](../app/android/app/src/main/assets/ocr)，无需另行下载。模型来源和许可见[第三方声明](../NOTICE.md)。更新模型时同步核对来源、许可与 [prepare_source.py](../tools/prepare_source.py) 中的 SHA-256。打包源码时会分别校验 Git 提交和 APK 中的模型、各架构原生库与许可文件。

## 离线语音

构建 APK 时，[prepare_voice.py](../tools/prepare_voice.py) 只取固定版本的 sherpa-onnx 运行库并校验 SHA-256。旧版构建缓存中的语音模型不会进入安装包。正式版只发 ARM64，原生库在 APK 中压缩存放，安装时由 Android 解压。

语音识别包独立发布。以下命令在仓库根目录运行。从上游获取并验证四个模型文件后重新打包。缓存位于 `app/android/.gradle/ledger-speech`，已有完整缓存可加 `--offline`。

```powershell
python -B tools/prepare_voice.py --pack app/build/Ledger-voice-xasr-v1.zip
pwsh -NoProfile -File app/mobile.ps1 schedule -Offline -SpeechPack (Resolve-Path app/build/Ledger-voice-xasr-v1.zip).Path
```

先构建一次 APK，生成 JVM 测试依赖。要核对两条线路，在上面的 `schedule` 命令末尾加 `-ModelScopePack <原始.tar.bz2路径>`。魔搭提供 k2-fsa 的固定版本归档，GitHub 提供 Ledger ZIP，两个归档解出的模型和词表必须逐字节相同。

下载地址、包大小和归档摘要见 [SpeechSources.kt](../app/android/app/src/main/kotlin/dev/sierror/ledger/SpeechSources.kt)。如需升级模型，同时更新 [SpeechArchive.kt](../app/android/app/src/main/kotlin/dev/sierror/ledger/SpeechArchive.kt) 的固定文件清单、归档布局、识别配置及测试。保留此前发布的语音包。

从旧版升级时，检查语音转写和图片文字识别仍可独立使用。旧版整理模型的清理入口仅在应用私有目录中留有副本、未完成的下载或缓存时显示。升级本身不会删除文件。手动清理后确认原始导入文件、语音识别包和账本仍在，重启应用后清理入口消失。

## 自行签名

用自己的密钥库设置 `LEDGER_KEYSTORE`（绝对路径）、`LEDGER_STORE_PASSWORD`、`LEDGER_KEY_ALIAS`、`LEDGER_KEY_PASSWORD`，再运行下列命令。长期发布的分支请更换应用 ID 和 `app/lib/connections.dart` 中的仓库地址，并同步电脑助手的源码链接。

```powershell
pwsh -NoProfile -File app/mobile.ps1 publish -Architecture android-arm64
python -B tools/prepare_source.py app/build/Ledger-1.1.3-android-arm64-signed.apk Ledger-1.1.3-source.zip
```

`publish` 仅在本地签名。源码包从当前 Git 提交生成，构建前先提交并核对工作树。[GitHub Actions](../.github/workflows/ci.yml) 不持有正式密钥，也不会自动发布。联网测试和需要本地图片样本的测试默认跳过。

## 什么时候跑完整检查

- 推送到 dev、main 或版本标签时，`metadata` 快速核对版本、许可、图标及配套工具。标签必须与应用版本一致。
- 只有 PR 产生合并要求的 `verify`。仅改说明文档时跑快速检查。仓库所有者只修改 CI 脚本、工作流及这些文档时，也会验证分流规则，免去重复编译。
- 代码 PR 默认在云端跑完整检查，包括外部贡献。手动运行 Android CI 始终执行完整检查。

在仓库根目录运行 `python -B tools/ci.py` 可本地执行同一套完整检查。只想做快速检查时加 `--quick`。完整检查使用测试签名，不要求提供发布密钥。

### 维护者复用本地结果

1. 先审查代码。只在可信的本仓库分支上使用自己的 GitHub CLI 登录。推送提交后，开 PR 前在干净工作区运行 `python -B tools/ci.py --report`。依赖已缓存时可以加 `--offline`。
2. 全部通过且工作区未变时，脚本向这个提交写入 `ledger/local-android` 状态，仅报告结果和 Git 目录树标识。它代表仓库所有者对本地运行结果的确认。不会上传 APK、日志或密钥。
3. 正常开 PR。GitHub 核对来源仓库、报告者、提交及预合并后的完整目录树，全部匹配才复用结果。有改动、来自 fork、读取不到结果或没有上报时自动完整检查。已在运行的 PR 不会中途切换模式。

不要用跳过 CI 的提交标记代替检查。分支保护需要 PR 的 `verify` 返回结果。
