# 参与 Ledger

Ledger 是一款本地优先的 Android 记账应用。欢迎提问题、改进文档、提供复现步骤、测试开发版或提交代码。整个过程使用公开仓库中的说明、虚构样本和 GitHub 讨论。

[查 Issue](https://github.com/Sierror0908/Ledger/issues) · [提反馈或交接](https://github.com/Sierror0908/Ledger/issues/new/choose) · [查现有 PR](https://github.com/Sierror0908/Ledger/pulls) · [版本计划](docs/roadmap.md) · [设计原则](DESIGN.md) · [代码地图](ARCHITECTURE.md)

## 先选一种参与方式

| 你现在的情况 | 怎么参与 |
| --- | --- |
| 发现问题、找不到入口或有想法 | 先搜已开及已关的 Issue 和 PR。已有讨论就补版本和新证据，找不到再建 Issue。提供反馈不需要会编程。 |
| 手上有原型，但没时间继续 | 选「实现线索与交接」，留下公开分支或提交、已经跑过的测试和具体缺口。也可只写思路，后续由愿意接手的人继续。 |
| 愿意把修改跟进到可以合并 | 选一个 Issue，在下面说明准备做什么。确认没人重复做，再从 `dev` 开分支。未做完且希望讨论时开 Draft PR。 |
| 仅修错字、链接或无行为变化的小文档问题 | 可直接向 `dev` 提 PR，注明原因和检查方式。发布流程与稳定分支的例外由维护者安排。 |
| 可能导致账本受损、越权访问、隐私暴露等安全问题 | 暂停可能扩大影响的操作，按[安全说明](SECURITY.md)私下联系。不要在公开表单里放敏感复现细节。 |

**Issue 负责说明问题和验收条件，PR 负责交付改动。** 代码改动先关联 Issue。如果已经开了 PR，可以补建或引用现有 Issue，再把链接补到 PR 开头，无需重开。

## 1. 先对齐要解决的事

- 可以从 [good first issue](https://github.com/Sierror0908/Ledger/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22) 或 [help wanted](https://github.com/Sierror0908/Ledger/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22) 开始。标签下暂时没有任务时，也欢迎复现已有问题。
- 认领时写一句「我准备处理……，预计涉及……，会用……验证」。被认领的任务先与原作者协调。能帮忙测试一部分也很有用。
- 新功能、跨页重排、账务规则、文件格式、权限、联网、第三方服务和新增依赖，先等维护者在 Issue 确认范围、兼容方案与验收标准，再大规模编码。复现已确认的小缺陷可直接开始。
- 先确认版本。正式版看对应的 [Release](https://github.com/Sierror0908/Ledger/releases)，正在开发的代码看 [dev](https://github.com/Sierror0908/Ledger/tree/dev)。预发布、未合并的 PR 与公开稳定包可能有不同入口。

## 2. 在自己的分支开发

GitHub 上点 Fork，得到自己的副本。只复制了默认分支也可以。把下面的 YOUR_NAME 换成你的 GitHub 用户名，分支名按实际问题修改。

```sh
git clone https://github.com/YOUR_NAME/Ledger.git
cd Ledger
git remote add upstream https://github.com/Sierror0908/Ledger.git
git fetch upstream --tags
git switch -c fix/import-preview upstream/dev
```

`origin` 指你的副本，`upstream` 指官方仓库。已有副本先用 `git remote -v` 核对，已有 upstream 就跳过添加命令。`main` 留给稳定发布和维护者协调的紧急修复。实验放独立分支或受控开关，不能顺带改变默认授权。

按[构建说明](docs/build.md)准备 Flutter、Android SDK、JDK 与项目依赖。先用示例账本走一遍原路径，再检查[设计](DESIGN.md)与[模块边界](ARCHITECTURE.md)。不要依赖维护者的电脑、签名、真实支付记录或付费服务。

```sh
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
cd ..
```

先单跑相关用例，再跑上面适用的检查。新增能力覆盖正常路径与关键边界。修复缺陷尽量留下可复现的回归测试。文档改动检查示例、路径和链接即可。无法完成某项就注明缺口、原因和复测步骤，不需要为了提 PR 购置设备。

## 3. 提交前核对影响

| 改了什么 | 需要说明或验证什么 |
| --- | --- |
| 金额、账户、日期、状态 | 金额方向、币种与精度，转账两端及费用，预算与报告口径，撤销、重复提交、重开。用同一组数据核对明细与汇总。 |
| 持久化、导入、备份 | 旧数据、部分失败、取消、查重、恢复与回滚。追加流水与整本替换应清楚区分。 |
| 页面或交互 | 记录操作前后，附虚构数据截图。动效用短录屏。检查空状态、窄屏、大字、明暗、返回、减少动效和无障碍。触感与流畅度注明设备和构建。 |
| Android、系统服务、助手 | 检查离线、拒绝或撤销授权、金额隐藏、失败重试。说明发往哪里、发什么、如何取消。另做[对应检查](docs/build.md)。 |
| 新资源和依赖 | 说明必要性、来源、许可、包体与离线影响。按需更新 [NOTICE](NOTICE.md) 及 [PRIVACY](PRIVACY.md)。 |

禁止上传真实账本、完整支付通知、未脱敏截图、账号凭据、设备标识、签名文件或未经允许的素材。AI 辅助改动遵守相同标准，提交人应理解实现、核对测试结果并能解释风险。

## 4. 提 PR 并跟进

在仓库根目录检查 `git status -sb` 和 `git diff`，逐项暂存相关文件，再执行以下命令。

```sh
git diff --cached --check
git diff --cached
git commit -m "fix: 保留取消导入前的账本状态"
git push -u origin HEAD
```

在 GitHub 的 **Compare & pull request** 页面选择目标仓库 `Sierror0908/Ledger`，**base 选 dev**，compare 选自己的功能分支。使用模板关联 Issue，说明改了什么、没改什么、实测结果和未测项。一个 PR 围绕一个可验收的结果。不要夹带全库格式化、无关重构、版本号或安装包。

- 上游变化时先 `git fetch upstream`，在工作区干净的前提下按需 `git merge upstream/dev`，解决冲突并重测。没有冲突且检查仍有效时无需频繁追赶。
- 收到评审后在原分支追加提交并回复具体修正或不同意见。首次贡献的检查可能需维护者批准。检查通过后仍需评审。合入 `dev` 后由维护者安排预发布和稳定版。
- 不能继续时，直接说「希望交接」，补上最新提交、未完成事项和下一步。维护者明确接手后停止重复修改。未获确认前请勿假定会有人代为完成。
- 贡献者负责本次修改的评审与相关回归。合并后的长期维护由项目共同承担。若 PR 停滞，维护者可按[交接流程](docs/maintainers.md)保留 Issue、关闭当前 PR，后续可以继续。

切勿在公开讨论中粘贴真实账本交给别人转换。用最小虚构样例说明字段和期望结果即可。
