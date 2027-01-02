# Ledger 代码地图

从一次真实操作开始。Android 上的 Ledger 用 Flutter 展示界面、Dart 计算账务、Kotlin 对接系统。开发时先看[贡献指南](CONTRIBUTING.md)与[设计原则](DESIGN.md)。下面是公共代码的入口，具体实现以目标分支为准。

## 一笔支出怎样流过系统

1. **形成草稿。** 手动、语音、截图、支付候选与助手建议有各自的来源和授权。用户可以修正金额、商家、日期或付款账户。原图、转写文本和已经确认的流水应区分处理。
2. **确认并写入模型。** [book.dart](app/lib/book.dart) 下的 `LedgerBook` 管理账户、流水和计划。[model.dart](app/lib/model.dart) 定义 `Entry`、`Repeat` 等类型。核对金额方向、最小货币单位、日期、账户与关联标识。账务规则在这一层共用。
3. **保存并反馈。** 从 [overview.dart](app/lib/overview.dart) 的 `persist` 追到 [storage.dart](app/lib/storage.dart) 的 `Library.save`。设置、账本和备份各有失败状态。界面提示、重试、索引与系统同步要对应实际写入结果。导入与恢复的页面入口见 [library.dart](app/lib/library.dart)。
4. **解释数字。** 概览、日历、预算、报告、钱包、搜索和助手针对不同问题查询同一套数据。明细和该入口的汇总要能互相解释。桌面组件、通知与助手同时遵守金额隐藏和授权边界。

可以用一笔早餐来核对。在余额 120 元的账户记 15 元早餐，重新打开应剩 105 元。把早餐排除出预算，付款余额仍为 105 元，支出报告仍有 15 元。撤销这一笔后检查账户、明细、预算及桌面是否一起恢复。

## 改哪里，先跑什么

以下文件名分别相对于 [app/lib](app/lib)、[app/test](app/test) 与 [Android 原生目录](app/android/app/src/main/kotlin/dev/sierror/ledger)。在 `app` 下以 `flutter test --no-pub test/book_test.dart` 的方式单跑。表中是起点，系统功能还需按[构建与测试](docs/build.md)检查。

| 用户任务 | 源码入口 | 先读的测试 |
| --- | --- | --- |
| 记账、转账、汇率和退款 | `book.dart`、`model.dart`、`accounts.dart`、`precision.dart`、`booked_rates.dart`、`refunds.dart` | `book_test.dart`、`booked_rates_test.dart`、`refund_views_test.dart` |
| 随手记、商家与普通录入 | `composer.dart`、`classic_composer.dart`、`merchant_editor.dart`、`draft_ticket.dart` | `quick_account_test.dart`、`entry_privacy_test.dart` |
| 图片、语音、支付候选 | `intake.dart`、`structured_intake.dart`、`receipt_scan.dart`、`hold_voice.dart`、`payment_receipt.dart`、`ReceiptOcr.kt`、`PaymentListener.kt` | `intake_test.dart`、`hold_voice_test.dart`、`receipt_scan_test.dart` |
| 周期账单、提醒及桌面组件 | `schedule.dart`、`bills.dart`、`home_widgets.dart`、`BillSchedule.kt`、`Reminders.kt`、`HomeWidgets.kt` | `bills_test.dart`、`home_widgets_test.dart`，原生 schedule 检查 |
| 概览、日历、预算、报告 | `overview.dart`、`classic_calendar.dart`、`calendar_zoom.dart`、`budgets.dart`、`classic_report.dart`、`analysis.dart` | `calendar_report_journeys_test.dart`、`budget_detail_consistency_test.dart`、`report_interaction_test.dart` |
| 钱包、多卡与往来 | `account_editor.dart`、`cards.dart`、`wallet.dart`、`liability.dart` | `account_editor_layout_test.dart`、`wallet_paths_test.dart` |
| 备份、恢复及追加 | `library.dart`、`storage.dart`、`migration.dart`、`statement_import.dart`、`backup_vault.dart`、`AppGate.kt` | `migration_test.dart`、`recovery_test.dart`、`backup_vault_test.dart` |
| 设置、外观与辅助功能 | `settings.dart`、`settings_row.dart`、`appearance.dart`、`button_motion.dart` | `setup_checklist_test.dart`、`accessibility_privacy_test.dart`、`dock_appearance_test.dart` |
| 在线助手、手机与电脑 | `chat_access.dart`、`chat_approval.dart`、`chat_tools.dart`、`LedgerLink.kt`、`tools/` 下的配套脚本 | `chat_access_test.dart`、`chat_execution_test.dart`、`phone_agent_test.dart` |

## 跨模块改动先确认三件事

- **谁拥有状态。** 许多页面通过 Dart 的 `part` 与 `extension` 共享 `_OverviewState`。先从 [main.dart](app/lib/main.dart) 和 [overview.dart](app/lib/overview.dart) 找入口，同名概念还要查调用处。不同文件仍可能修改同一偏好、缓存或异步回调。多人改同一入口时先在 Issue 分好范围。
- **谁可以修改账本。** 识别结果、助手建议和周期计划有不同确认条件。不得因看过设置、打开通知权限或下载模型而扩大入账授权。处理迟到结果时核对账本归属，保留用户更正。
- **哪些数据要延续。** 新持久化字段要考虑旧值、撤销、导入导出、失败重试与恢复。改展示偏好不能改变金额。新增服务先说明离线退路、授权、数据去向和包体影响。

### 语音和图片如何形成草稿

- 转写和 OCR 在本机完成。快速整理使用 `intake.dart` 和 `receipt_scan.dart`，无密钥也能核对和手填。语音快速整理和在线整理都只接受单笔收支，遇到多笔提示分开说。
- `services.dart` 分开管理语音与图片授权。图片请求只接受从 OCR 筛选出的 `ImageEvidence`。目的地改变或撤销授权后不能复用原请求。外部分享还需用户在核对页点在线整理。
- `structured_intake.dart` 负责请求时限、取消和账本版本。模型响应交给账本层的 `speech_structured.dart` 或 `image_structured.dart`。语音金额需对应原话中的独立片段，图片金额需指回原始行号，商家、日期、分类和账户在本机核对。无法验证时保留快速结果，不把模型短句交回快速整理。
- `receipt_cleanup.dart` 核对同一图片的两套识别结果。用户勾选或编辑后冻结该图片。`receipt_review.dart` 提供图片多笔核对界面，继续使用 `ReceiptMatch`、`postReceipts` 和 `undoReceipts` 查重、提交及撤销。模型接口没有入账能力。
- 用 `speech_structured_test.dart`、`image_structured_test.dart` 和 `receipt_cleanup_test.dart` 验证字段与授权。用 `feature_journeys_test.dart` 和 `receipt_review_test.dart` 验证完整交互，测试不得发送真实用户数据。
