<p align="center">
  <img src="docs/images/ledger.svg" width="76" alt="">
</p>

<h1 align="center">Ledger</h1>

<p align="center">一款离线可用的 Android 记账本。每天一张小票，翻着看账。</p>

<p align="center">
  <a href="https://github.com/Sierror0908/Ledger/releases/latest"><img src="docs/images/version.svg" alt="下载 v1.1.2"></a>
  <img src="docs/images/android.svg" alt="Android 7.0 及以上">
  <a href="docs/build.md"><img src="docs/images/flutter.svg" alt="Flutter"></a>
  <a href="LICENSE"><img src="docs/images/license.svg" alt="AGPL-3.0-only"></a>
</p>

<p align="center">
  <a href="https://github.com/Sierror0908/Ledger/releases/download/v1.1.2/Ledger-1.1.2.apk"><strong>下载 APK · ARM64</strong></a>　·　<a href="https://sierror.lanzout.com/b0j25q14d">国内镜像</a>（5n00）　·　<a href="CHANGELOG.md">更新记录</a>　·　<a href="PRIVACY.md">隐私说明</a>　·　<a href="CONTRIBUTING.md">参与开发</a>
</p>

<p align="center">
  <a href="docs/images/overview.png"><img src="docs/images/overview.png" width="31%" alt="概览 · 京东等 8 笔收支和日期尺"></a>
  <a href="docs/images/report.png"><img src="docs/images/report.png" width="31%" alt="月报 · 累计支出、同期对比和预算线"></a>
  <a href="docs/images/wallet.png"><img src="docs/images/wallet.png" width="31%" alt="钱包 · 银行卡和支付账户"></a>
</p>

<p align="center">Ledger 1.1 · 示例账本 · 已加载品牌图标 · 点图查看原图</p>

## 1.1 新增了什么

从 1.1.2 起，发现新版就能在应用内下载。旧版用户可先从上方下载 APK，直接覆盖安装，保留原有账本。镜像可能稍晚同步，请核对版本号。

- **说一句**　首次按提示安装语音识别包，再按住「＋」说「昨天咖啡十二块五」。一次说一笔，多笔请分开说。松手后核对草稿，说错了可以改，也可以上滑取消。
- **选几张图**　从相册分享账单或付款截图，一次最多 12 张。缺时间、疑似重复的流水会标出来，勾选后再记入。
- **问账本**　试试「本月支出饼图」。本机助手可以离线画图，在线助手还能按要求改账。默认只读，切到「修改需批准」后，每笔改动仍要你确认。

<p align="center">
  <a href="docs/images/voice.png"><img src="docs/images/voice.png" width="31%" alt="语音记账 · 按住说话，上滑取消"></a>
  <a href="docs/images/receipts.png"><img src="docs/images/receipts.png" width="31%" alt="图片记账 · 勾选三笔，另一笔待补时间"></a>
  <a href="docs/images/assistant.png"><img src="docs/images/assistant.png" width="31%" alt="本机助手 · 本月支出占比"></a>
</p>

<p align="center">语音和图片使用模拟输入，展示识别与核对界面。</p>

## 从今天翻到上个月

点「＋」选分类和商家，常买的早餐可以存进「随手记」。在概览左右滑动小票，一次翻一天，拖动日期尺能更快找到上周的某一笔。

双指缩放日历，从全年收支看到当天流水。想看发薪日到今天花了多少，在报告里选「自选」，拖动两端调整日期。再切到「商户」，看看最常去哪家店。

<p align="center">
  <a href="docs/images/entry.png"><img src="docs/images/entry.png" width="31%" alt="记一笔 · 餐饮分类、常用商家和付款账户"></a>
  <a href="docs/images/calendar.png"><img src="docs/images/calendar.png" width="31%" alt="日历 · 12 月 29 日的地铁和早餐"></a>
  <a href="docs/images/categories.png"><img src="docs/images/categories.png" width="31%" alt="报告 · 按分类或商户查看支出去向"></a>
</p>

## 换成自己的账本

在概览点「使用个人账本」。示例数据会单独保留。「待设置项」里，看过的项目会打勾，保留默认值也可以。点分组标题旁的「忽略」可略过整组剩余项。也可以选「7 天后提醒」或「不再提醒」。

| 想做的事 | 在哪里 |
| --- | --- |
| 每周控制开销，每月从发薪日算起 | 在「设置 → 预算」选周预算或月预算，分别设置每周和月报的起始日。 |
| 核对订阅和房租 | 在「周期账单」标记本期已扣。点错了可以原位撤销。 |
| 外币订阅用人民币卡付款 | 在周期账单里选原币和人民币账户。开启自动记账后按扣款日汇率折算，缺少当日报价时可手填实扣金额。 |
| 整理账户 | 长按钱包卡片拖动排序。转账时可单列手续费，也能记录借还款。 |
| 从旧账单接着记 | 在「数据与备份 → 导入数据」选择人民币收支流水（CSV 或 JSON），预览并查重。换机前请导出 JSON，导出的明文文件请妥善保管。 |

## 开发版

正在测试 **1.1.3-dev.2**，改动见[更新记录](CHANGELOG.md)。下方链接指向已发布的 1.1.3-dev.1。

[下载开发版 · ARM64](https://github.com/Sierror0908/Ledger/releases/tag/v1.1.3-dev.1)　·　[稳定版 1.1.2](https://github.com/Sierror0908/Ledger/releases/tag/v1.1.2)

开发版会覆盖安装正式版。建议先导出 JSON 备份并妥善保管。切回稳定渠道后，等更高版本的正式版发布再更新，请勿卸载降级。

- 概览的「周期账单」可添加或管理计划。点「未来 30 天」查看从今天起各期的原币合计与明细。人民币卡支付外币订阅时，预览显示订阅原价，入账后保留实扣金额。
- 在「设置 → 数据与备份 → 导出数据」选 **Excel** 核对收支、**CSV** 处理流水、**JSON** 换机或恢复。三种文件均未加密。

Excel 默认按自然月分表，也可按年或合并。点「汇总」中的表名可跳转到明细。每种币分别计算，收支结余等于收入减支出再加退款。转账与余额调整只列明细，手续费单列为支出。单张明细表超过 2 万笔时自动续表。

## 隐私与联网

无需注册，账本保存在手机上。图片识别已内置。语音识别包按需安装，装好后可离线使用。

在「设置 → 联网 → 语音识别包」选择魔搭下载。连接不畅时可改用 GitHub。也可以在电脑上[下载 Ledger 语音包 ZIP](https://github.com/Sierror0908/Ledger/releases/download/v1.1.1/Ledger-voice-xasr-v1.zip)，传到手机后直接导入，无需解压。两条线路使用同一套中英模型，已安装的无需重下。

想显示截图里的品牌图标，可以在「设置 → 联网」开启 Wi-Fi 下载，缓存后离线也能显示。

- **截图补记**　通过系统分享把付款截图交给 Ledger，核对后再入账。
- **汇率与助手**　汇率可以手填或联网更新。本机问答可离线使用。在线查账会先发送问题，读取账本或历史对话需要授权。授权可选「整个账本」「当前范围」或「仅这次」。
- **连接电脑**　在同一局域网内，用手机授权电脑查账。修改账单还需在手机上确认。[连接说明](app/android/app/src/main/assets/ledger-agent.md)

### 开发版使用说明

- **设置**　点「分类」直接编辑收支分类，支出网格下方可管理常用商家。「随手记」单独管理常用模板。
- **周期账单**　在概览点「周期账单」查看或添加。隐藏分区后仍可从搜索进入。在「设置 → 账单提醒」调整时间、免打扰和自动入账通知。到期提醒默认同日合并，也可逐笔提醒。
- **示例账本**　在设置的「使用引导」下方。练习后点「使用个人账本」即可开始记录，两本账分开保存。
- **语音与图片**　录音转写和图片识别都在手机完成。dev.2 默认快速整理，可分别授权在线整理。语音一次记一笔，图片可生成多笔草稿，逐笔核对、勾选再记入。在线整理时，语音发本次转写全文，图片发筛选后的账单文字，可能含金额、日期、消费对象、付款方式和个人信息。旧版图片授权已失效，不上传原图、录音和账本。
- **语音包**　点「魔搭下载 · 推荐」后可离开页面。下载完成后自动校验、安装。系统中止任务后，重新打开语音识别包即可继续。
- **自定义布局**　长按概览或报告中的分区，或在页面底部点「编辑布局」。拖动排序，点减号隐藏。隐藏随手记后，模板仍可使用。
- **支付识别**　此开发版暂停通知和支付成功页识别。旧选项和待核对记录保留。周期账单和手动导入付款截图仍可用。
- **导入数据**　选择兼容的 CSV 或 JSON 流水，确认后追加。其他格式可复制提示词，交给自己的 Agent 整理。恢复完整账本请单独选「从备份恢复」。
- **本机备份**　个人账本可选每天、每周、每月或关闭。备份在本机加密，卸载前请另行导出。
- **关于**　「更新渠道」可选稳定版或开发版，切回稳定版后等待更高版本。更新来源可选官方或其他 GitHub 公开仓库。自定义来源的下载在 GitHub 完成。

## 开发与许可

有问题、建议或只做了一半的尝试？先[查找已有讨论](https://github.com/Sierror0908/Ledger/issues)或[新建 Issue](https://github.com/Sierror0908/Ledger/issues/new/choose)。准备提交代码时，先读[贡献指南](CONTRIBUTING.md)。日常开发从 `dev` 开分支，PR 也选 `dev`。`main` 面向稳定版用户。

[现状与计划](docs/roadmap.md) · [产品设计](DESIGN.md) · [代码地图](ARCHITECTURE.md) · [维护与发布](docs/maintainers.md)

[构建与测试](docs/build.md) · [Android CI](.github/workflows/ci.yml) · [安全问题](SECURITY.md) · [第三方声明](NOTICE.md)

Ledger 采用 [GNU AGPL 3.0](LICENSE)（`AGPL-3.0-only`）。
