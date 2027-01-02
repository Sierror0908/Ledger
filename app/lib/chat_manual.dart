part of 'services.dart';

// Each entry pairs an optional, read-only navigation destination with local
// instructions. Never link to a command that itself performs an action (e.g.
// 金额隐私 toggles a setting immediately). The empty string is explanation only.
final ledgerHelp = Map<String, (String, String)>.unmodifiable({
  // Overview and entry
  'ticket': ('', '概览里左右滑小票，一次翻一天。点票面查看当天流水。'),
  'ruler': ('', '在小票下方左右拖日期尺，可以一次跨过多天。点「回到今天」复位。'),
  'entry': ('记支出', '轻点底部加号，选支出、分类和付款账户，输入金额后点「完成」。'),
  'income': ('记收入', '点底部加号切到「收入」，选分类和收款账户，输入金额后点「完成」。'),
  'transfer': ('转账', '点加号选「转账」，先选转出账户，再选转入账户。核对方向和金额后点「完成」。'),
  'transferFee': ('转账', '转账时点「转账设置」填写手续费。跨币种时核对实际到账，再确认转出和转入账户。'),
  'note': ('记支出', '在记账页点「备注」直接输入，点右侧省略号可展开编辑。'),
  'date': ('记支出', '首页点加号新建收支默认记在今天。补记时点日期选年月日，也可以在日历选好日期再记。想省去时间，在设置开启「只记日期」。'),
  'dateOnly': (
    SettingPage.dateOnly.command,
    '${SettingPage.dateOnly.path}。开启后，新记一笔和随手记只记到天。已有时间不变，周期账单仍可指定时刻。',
  ),
  'draft': ('', '在概览点草稿继续填写。拖走可丢弃，误删时点「撤销」。'),
  'edit': ('全部流水', '在「全部流水」点开原记录，点右上角「编辑」，改好后保存。'),
  'delete': ('全部流水', '点开原记录，点「删除」并核对影响。误删时可在底部提示里撤销。'),
  'repeat': ('全部流水', '在「全部流水」点开原记录，选「再记一笔」，核对日期和金额后再保存。'),
  'refund': ('全部流水', '打开原支出点「退款」，核对金额、退回账户和时间。已记成收入的，选「关联已有收入」。'),
  'undoRefund': ('全部流水', '打开退款记录，选「撤销退款」。原先关联的是已有收入时，选「解除关联」恢复为收入。'),
  'quick': (
    SettingPage.templates.command,
    '${SettingPage.templates.path}。添加常用项目，填金额和分类，打开「在概览显示」。',
  ),
  'quickAccount': (
    SettingPage.templates.command,
    '${SettingPage.templates.path}。编辑项目，在「支付方式」选固定账户、「每次选择」或「不绑定账户」。',
  ),
  'hold': (
    SettingPage.gestures.command,
    '${SettingPage.gestures.path} → 长按加号，可选「语音记账」或「随手记」。轻点加号仍是记一笔。',
  ),
  'voice': (
    SettingPage.gestures.command,
    '先装「语音识别包」，按住底部加号说「昨天咖啡十二块五」，松开看草稿，上滑取消。一次说一笔，多笔请分开说。若打开随手记，在${SettingPage.gestures.path} → 长按加号改为「语音记账」。',
  ),
  'correction': ('', '语音草稿里点「改文字」校对，金额也可直接用键盘重填。确认无误再点「完成」。'),
  'speechPack': (
    '语音识别包',
    '${SettingPage.speech.path} → 语音识别包。推荐魔搭，GitHub 备用。可在后台下载，暂停后回到这里继续。也可点「导入 ZIP」选择 Ledger 发布的原始语音包，无需解压。装好后按住底部加号说话，松开核对草稿。中英文识别在本机完成，无需 API。',
  ),
  'capture': (
    SettingPage.cleanup.command,
    '${SettingPage.cleanup.path}，语音整理和图片整理分别设置。语音一次记一笔，图片可核对多笔。快速整理在本机处理。启用在线整理后，语音发送转写全文（含金额），图片发送筛选后的账单文字，可能含金额、日期、消费对象、付款方式和个人信息。不发送原图、录音或账本。草稿确认后才入账。',
  ),
  'speech': (
    SettingPage.speech.command,
    '语音一次记一笔，多笔请分开说。先用「语音识别包」在本机转写，默认按本机规则快速整理。在${SettingPage.speech.path}开启「在线整理」后，转写文字会发给你选择的服务。两种方式都要核对草稿后再保存。',
  ),
  'speechOnline': (
    SettingPage.speech.command,
    '${SettingPage.speech.path} → 在线整理。关闭「跟随助手配置」可另选服务商和模型。录音在本机转写。同意后向所选服务发送本次转写全文，包括说出的金额，不发送录音或账本。语音一次记一笔，多笔请分开说。草稿确认后才入账。',
  ),
  'receiptCleanup': (
    SettingPage.receipt.command,
    '${SettingPage.receipt.path}。图片先在本机识别文字，默认按本机规则快速整理。在线整理可生成一笔或多笔草稿，核对后再入账。在线整理需单独同意，助手服务会收到筛选后的账单文字，可能含金额、日期、消费对象、付款方式和个人信息，不上传原图和账本。从其他应用分享的图片，在核对页点「在线整理」才会发送文字。改回「快速整理」即可关闭。',
  ),
  'screenshot': (
    '图片识别',
    '轻点加号，在输入金额前点左侧图片图标，或搜索「图片识别」。选账单列表、付款结果或支付通知截图，一次最多 12 张。本机识别后点每笔补全或改错，勾选需要的再确认记入。未选的不会入账。',
  ),
  'stopBilling': (
    SettingPage.recurring.command,
    '停止实际扣款需在订阅平台或支付渠道取消续费，Ledger 无法代办。只想停止记账，可到${SettingPage.recurring.path}，点开该账单选「暂停」。关闭「到期自动记一笔」则改为手动确认。',
  ),
  if (paymentCaptureEnabled) ...{
    'automatic': (
      SettingPage.payments.command,
      '在个人账本打开${SettingPage.payments.path}，选好应用，再授权「支付成功页」或「支付通知」。购物应用在「选择应用」里开启。云闪付回执可能缺少实际扣款卡，绑定账户后也需逐笔核对。微信支付、支付宝可为明确的人民币消费开启「自动入账」。',
    ),
    'paymentMissed': (
      SettingPage.payments.command,
      '付款后直接跳回商家、转账只显示在聊天里，都可能读不到结果。待对方收款不入账。回到个人账本，在${SettingPage.payments.path}查看连接状态，核对待确认支付和最近流水。漏记再用「截图补记」。',
    ),
    'paymentSupplement': (
      SettingPage.payments.command,
      '回到个人账本，先核对待确认支付和最近流水，避免重复。到${SettingPage.payments.path} → 截图补记，选择图片，在本机识别后补全缺项并确认。无需开启自动识别。',
    ),
    'paymentConnection': (
      SettingPage.payments.command,
      '到${SettingPage.payments.path}查看顶部状态。已授权但未启用时，点下方的开启提示。未连接时，点对应的「通知使用权」或「无障碍服务」重新开启。补记前先核对待确认支付和最近流水，避免重复。',
    ),
    'paymentPictures': (
      SettingPage.payments.command,
      '${SettingPage.payments.path} → 支付成功页。支持的设备可另行开启「图片补识别」。仅在微信支付、支付宝的独立成功页缺少可读金额时截取该窗口，在本机识别，不保存原图。结果需核对后记入。',
    ),
    'paymentReview': (
      SettingPage.payments.command,
      '${SettingPage.payments.path} → 待确认支付。核对金额、商家、账户和已有流水。已记过就点「忽略」，确认是未记的消费再点「确认记入」。转出只有确属消费时才选「记为支出」。',
    ),
  },
  'game': ('游戏充值', '在搜索里打开「游戏充值」，选择游戏和档位，核对金额和账户后再保存。'),
  'search': ('', '点顶部搜索，输入账目关键词或功能名称。选流水看详情，选功能进入对应页面。'),
  'shortcut': (
    SettingPage.gestures.command,
    '${SettingPage.gestures.path} → 长按搜索。选常用功能后，长按搜索图标即可直达。',
  ),
  'entries': ('全部流水', '点搜索，打开「全部流水」。要找某一笔，也可直接搜索商家或备注。'),

  // Planning and analysis
  'budget': ('每月预算', '${SettingPage.budget.path} → 每月预算，填写月总额。周预算和月预算可分别设置。'),
  'weekly': (
    '每周预算',
    '${SettingPage.budget.path} → 每周预算，填写周总额。每周从哪天开始可在同页的「每周起始日」调整。',
  ),
  'budgetCycle': (
    SettingPage.budget.command,
    '${SettingPage.budget.path} → 概览显示，选择周预算或月预算。切换显示不会改掉已设金额。',
  ),
  'categoryBudget': ('分类预算', '${SettingPage.budget.path} → 分类预算，选要限制的分类，填写额度。'),
  'exclude': ('记支出', '记支出时点备注右侧的省略号，打开「不计入预算」。这笔仍影响支出和账户余额。'),
  'weekStart': (
    SettingPage.budget.command,
    '${SettingPage.budget.path} → 每周起始日，选一周的第一天。',
  ),
  'monthStart': (
    SettingPage.budget.command,
    '${SettingPage.budget.path} → 月报起始日。选发薪日可按工资周期看月报。',
  ),
  'category': (
    SettingPage.book.command,
    '${SettingPage.book.path}。点主分类可管理二级分类，长按可排序。',
  ),
  'merchants': (
    SettingPage.merchants.command,
    '${SettingPage.merchants.path}。先选分类，再添加、修改或长按拖动商家。',
  ),
  'calendar': ('日历', '在日历点「年、月、日」或双指缩放。月历点日期看当天流水，再点一次进入日视图。'),
  'calendarMarks': ('日历', '点日历的「ⓘ」看图例。小字是净支出，＋或绿点表示收入，空圈是待办，小卡片是还款日。'),
  'range': ('日历', '月历点「选区」后点起止两天，或在月历长按拖选。点「查看报告」分析这段时间。'),
  'report': ('报告', '在报告选周、月、年或自选。沿趋势线拖动比较两期支出，点分类查看明细。'),
  'window': ('报告', '报告 → 自选。在日历选起止日期，拖动时间窗口可平移区间。'),
  'distribution': ('报告', '在报告选好时间，打开支出去向，按分类或商户查看对应流水。'),
  'suggestions': (
    '建议',
    '${SettingPage.layout.path} → 建议。可按类型关闭，或在单条建议里选「本月隐藏这条」。',
  ),

  // Accounts and recurring items
  'wallet': ('账户管理', '在钱包点「账户」一行查看余额。点账户可查看详情或编辑。'),
  'addAccount': ('添加账户', '钱包右上角点「＋」，选择账户类型，填写名称、币种和余额后保存。'),
  'card': ('账户管理', '在钱包打开银行卡，点「编辑」。银行、账户名、尾号和卡组织可以分别设置。'),
  'cardFace': ('账户管理', '打开账户编辑页，在「卡面」选样式，或点「相册卡面」选自己的图片。'),
  'stack': ('钱包', '钱包里点卡片抽出，再点放回。要调整顺序，长按卡片后上下拖动。'),
  'balance': ('钱包', '在钱包点开账户，选「调余额」并填写实际余额。负债账户对应「调欠款」。'),
  'assets': ('钱包', '钱包顶部看净资产。点开账户看余额和该账户的流水。'),
  'projection': ('钱包', '在钱包打开「余额推演」，选时间范围，查看计划收支后的最低余额和缺口。'),
  'archive': ('账户管理', '在账户编辑页底部选择「归档账户」。有流水的账户归档后会保留历史记录。'),
  'debt': ('欠款', '钱包 → 欠款，点开一笔查看待还金额和还款日。登记新欠款可搜索「欠款借出」。'),
  'newDebt': ('欠款借出', '搜索「欠款借出」，选借入、借出或垫付，核对金额和关联账户后保存。'),
  'receivable': ('别人欠我', '钱包 → 别人欠我。选借出或垫付记录登记收回。已记的支出也可在详情里「标为垫付」。'),
  'credit': ('钱包', '在钱包打开信用卡，编辑额度和还款日。还钱时点「还款」，确认付款账户和金额。'),
  'bills': ('周期账单', '概览 → 周期账单。点「未来 30 天」看从今天起尚未入账的各期支出，按原币汇总。选一期可查看详情。'),
  'newBill': ('加账单', '搜索「加账单」选择服务。也可在记账页点日期，选择重复周期。'),
  'interval': ('周期账单', '编辑周期账单，点「周期」选「按天重复」，填间隔天数后保存。'),
  'paid': ('周期账单', '在周期账单打开本期，点「标记已扣」。误记时回到同一期，点「撤销已扣」。'),
  'pause': ('周期账单', '打开该周期账单，只漏一期选「跳过本期」。以后不再扣选「取消账单」，以往流水保留。'),
  'billing': (
    SettingPage.recurring.command,
    '在个人账本打开${SettingPage.recurring.path}，开启「到期自动记一笔」，核对「起始日期」。编辑需要的账单，在「更多设置」里开启「到期自动记一笔」。只记录到期流水，不会发起扣款。未运行时下次打开会补记。',
  ),
  'foreignBill': ('周期账单', '账单币种选原价币种，支付方式选实际扣款账户。按扣款日汇率折算，确认前可核对实扣金额。'),
  'billIcon': ('周期账单', '编辑周期账单，点账单图标，可从缓存、在线搜索或相册选择。'),
  'reminder': (
    SettingPage.reminders.command,
    '${SettingPage.reminders.path}，开启「到期提醒」后可设时间、逐笔提醒和自动入账通知。免打扰时段内跳过通知，结束后不补发。已有账单的提前天数在各自编辑页调整。',
  ),
  'missingReminder': (
    SettingPage.reminders.command,
    '在个人账本打开${SettingPage.reminders.path}，开启「到期提醒」。确认提醒时间不在免打扰时段内，检查系统通知和后台运行权限，再点「刷新提醒」。仍收不到提醒时，点右上角的 ⓘ 查看排查步骤。',
  ),

  // Appearance and device settings
  'film': (
    SettingPage.lock.command,
    '${SettingPage.lock.path} → 卡片保护膜。关闭后无需撕膜。只看一张卡时可上下揭膜，查看后点「贴回膜」。',
  ),
  'hide': (
    SettingPage.lock.command,
    '点钱包的眼睛显示或隐藏金额，也可在${SettingPage.lock.path} → 隐藏金额里切换。',
  ),
  'gestures': (
    SettingPage.gestures.command,
    '${SettingPage.gestures.path}，可设置长按加号、长按搜索、震动反馈和减弱动效。',
  ),
  'motion': (
    SettingPage.gestures.command,
    '${SettingPage.gestures.path} → 减弱动效。开启可减少切换和翻动动画。',
  ),
  'haptics': (
    SettingPage.gestures.command,
    '在${SettingPage.gestures.path}里切换「震动反馈」。',
  ),
  'theme': (
    SettingPage.appearance.command,
    '${SettingPage.appearance.path}，选择跟随系统、浅色或深色。',
  ),
  'dock': (
    SettingPage.appearance.command,
    '${SettingPage.appearance.path} → 控件样式，选择底栏风格。可单独开关「图标下显示文字」。',
  ),
  'pool': (
    SettingPage.appearance.command,
    '${SettingPage.appearance.path} → 日历水池，可开启或关闭日历的水面效果。',
  ),
  'layout': (
    SettingPage.layout.command,
    '${SettingPage.layout.path}，选「概览」或「报告」。拖动右侧手柄调整顺序，点减号隐藏，点加号恢复，最后点「完成」。在「打开时先看」可选小票或汇总。',
  ),
  'tiles': (
    SettingPage.layout.command,
    '${SettingPage.layout.path}。点左边小卡或右边小卡更换指标，也可开关「今日价签」。',
  ),
  'widgets': ('桌面组件', '长按手机桌面空白处，选小组件 → Ledger。添加后长按组件可调整尺寸。'),
  'widgetMoney': (
    '桌面组件',
    '${SettingPage.layout.path} → 桌面组件，打开「桌面显示金额」。开启应用锁时桌面金额仍会隐藏。',
  ),
  'lock': (
    SettingPage.lock.command,
    '${SettingPage.lock.path} → 应用锁，选择自动锁定时间并通过系统身份验证。开启后限制截屏并隐藏桌面金额。',
  ),
  'language': (
    SettingPage.language.command,
    '${SettingPage.language.path}，可选简体中文或 English。',
  ),
  'setup': (
    SettingPage.setup.command,
    '个人账本中，从概览或设置打开「待设置项」。看过即打勾，保留默认值也算。点「忽略」可略过一组，底部可恢复单项提醒。选「7 天后提醒」或「不再提醒」后，仍可搜索「待设置项」找回。',
  ),
  'guide': (
    SettingPage.guide.command,
    '${SettingPage.guide.path}，可重新查看小票、日期尺、日历、报告和钱包的用法。',
  ),
  'appearance': (
    SettingPage.appearance.command,
    '${SettingPage.appearance.path}，可调整配色、日历水池和底栏样式。',
  ),
  'bookSettings': (
    SettingPage.book.command,
    '${SettingPage.book.path}，在支出分类下方可管理常用商家。编辑模板请到${SettingPage.templates.path}。',
  ),
  'settings': ('全部设置', '点钱包右上角的齿轮打开设置，可在顶部搜索功能名。也能在全局搜索里选「全部设置」。'),

  // Files, integrations and privacy
  'books': (
    SettingPage.sample.command,
    '${SettingPage.sample.path}，可切到示例账本。在示例中选「使用个人账本」即可切回。两本账分开保存。',
  ),
  'sample': (
    SettingPage.sample.command,
    '在示例账本打开${SettingPage.sample.path}。可补全往年示例或重置示例账本。',
  ),
  'backup': (
    SettingPage.data.command,
    '${SettingPage.data.path} → 本机备份。自动备份可选每天、每周、每月或关闭，也可立即备份。本机备份用设备密钥加密。换机、卸载前请导出 JSON 并妥善保管，导出的文件未加密。',
  ),
  'export': (
    SettingPage.data.command,
    '${SettingPage.data.path} → 导出数据。电脑查账选 Excel，可按月、按年分表或合并，点汇总表里的表名查看明细。CSV 是单张流水表。换机或恢复账本选 JSON。三种文件均未加密。',
  ),
  'restore': (
    SettingPage.data.command,
    '${SettingPage.data.path} → 从备份恢复。先备份当前账本，再选择完整 JSON 备份，核对预览后点「替换账本」。联网设置和密钥保留。要保留原有流水，选「导入数据」。',
  ),
  'import': (
    SettingPage.data.command,
    '${SettingPage.data.path} → 导入数据 → 选择流水文件。CSV 或 JSON 需有日期、名称、收支方向和金额，时间可留空。每次最多 10000 笔。Excel 可先另存为 CSV。核对重复项和跳过项后追加，保留原有流水。存根明文备份要保留账户和转账关系请先备份，再选「从备份恢复」。',
  ),
  'convert': (
    SettingPage.data.command,
    '${SettingPage.data.path} → 导入数据 → 复制整理提示词。Ledger 不上传账单。去除敏感信息后，自行将提示词和账单交给可信的 Agent 整理成 JSON，再点「选择流水文件」预览查重后导入。',
  ),
  'network': (
    SettingPage.network.command,
    '${SettingPage.network.path}，可使用推荐设置或逐项选择。「允许 AI 联网」用于问答与在线整理。服务商和密钥在「AI 助手」设置。',
  ),
  'brands': (
    SettingPage.network.command,
    '${SettingPage.network.path} → 品牌图标。打开后可选「仅用 Wi-Fi 下载」，未下载时显示首字或简图。',
  ),
  'icon': (
    SettingPage.network.command,
    '点账户或账单的图标可选相册图片。需要联网找图时，先在${SettingPage.network.path}开启「在线搜图」。',
  ),
  'cache': (
    SettingPage.network.command,
    '${SettingPage.network.path} → 图标缓存，查看已下载的品牌图标。',
  ),
  'rates': (
    SettingPage.rates.command,
    '${SettingPage.rates.path}，选择币种查看报价。要自动更新，去${SettingPage.network.path}打开法币汇率和自动更新报价。',
  ),
  'base': (
    SettingPage.rates.command,
    '${SettingPage.rates.path} → 本位币，选择汇总和预算使用的币种。各账户和账单仍保留原币种。',
  ),
  'coins': (
    SettingPage.rates.command,
    '${SettingPage.rates.path} → 报价来源，开启「数字资产报价」，返回后点「立即更新报价」。',
  ),
  'quotes': (
    SettingPage.rates.command,
    '${SettingPage.rates.path}，选币种后点「手动报价」。要继续联网更新，选「恢复在线报价」。',
  ),
  'assistant': (
    SettingPage.assistant.command,
    '点概览上方的助手，选「本机」可离线查账。在${SettingPage.assistant.path}配置服务商后可开启「默认在线回答」。普通聊天发送当前问题，不需授权查账。问功能用法时可按需查阅本版本说明书。',
  ),
  'model': (
    SettingPage.assistant.command,
    '${SettingPage.assistant.path}，选择服务商，填写 API 密钥并选模型。自定义接口还要填写服务地址。',
  ),
  'effort': (
    SettingPage.assistant.command,
    '${SettingPage.assistant.path} → 思考强度。支持的模型也可在对话输入框切换。',
  ),
  'history': (
    SettingPage.assistant.command,
    '在助手顶部查看历史对话。${SettingPage.assistant.path} → 保留对话，关闭会清空已保存的对话。',
  ),
  'privacy': (
    SettingPage.assistant.command,
    '${SettingPage.assistant.path} → 账本权限，默认「只读」。要让在线助手提出增删改建议，选「修改需批准」。读取数据另行授权，改账仍需逐笔确认。',
  ),
  'read': (
    SettingPage.assistant.command,
    '查账时核对日期和字段。「仅这次」只发送一次。「当前范围」在本次对话、账本未变时可复用，比如看过整月再查已授权的一天。未分享的明细或备注会另行询问。「整个账本」仅本次对话有效。长期授权在${SettingPage.assistant.path} → 始终允许读取，允许当前服务商和模型按需读取本账本、备注和本对话记录。',
  ),
  'proposal': (
    SettingPage.assistant.command,
    '点在线助手顶部的盾牌，或在${SettingPage.assistant.path} → 账本权限，选「修改需批准」。可逐笔新增、修改或删除普通收支。多笔匹配时先选一笔，每次都要核对并保存或确认删除。转账和关联退款请在流水里处理。',
  ),
  'computer': (
    SettingPage.computer.command,
    '手机和电脑连同一局域网。${SettingPage.computer.path} → 复制连接指令，发给电脑上的 Agent，在手机核对数字并授权。',
  ),
  'computerAccess': (
    SettingPage.computer.command,
    '在「连接电脑」里设置单次连接时长，配对时选择访问范围。记住电脑后，下次仍需确认权限。',
  ),
  'updates': (
    SettingPage.about.command,
    '${SettingPage.about.path} → 检查更新。「更新渠道」可选稳定版或开发版，切回稳定版后等待更高版本。「更新来源」可选官方或自定义 GitHub 仓库。自定义来源在 GitHub 下载，官方包下载后点安装，由 Android 确认。GitHub 不通时在「关于」点「国内镜像」，会复制提取码并打开蓝奏云。自动检查在「${SettingPage.network.path}」开启；稍后提醒会暂缓一天，跳过只对该版本生效，仍可手动检查。',
  ),
  'source': (
    SettingPage.about.command,
    '${SettingPage.about.path}，可查看版本、项目源码和开源许可。',
  ),
});

const _reviewApps = '云闪付|购物应用|京东|美团|美团外卖|拼多多|淘宝|淘宝闪购|饿了么';
const _paymentMiss =
    '(微信支付|微信付款|支付宝|$_reviewApps|转账|支付成功页|自动记账)(怎么|为什么|后|了|一直|都|完全|就是){0,3}(没(有)?|未|不)(触发|识别|反应|入账|记账|记上)';
final _paymentHelpRequest = RegExp(r'^(截图补记|账单补记)$|' + _paymentMiss);

// Match the more specific task before its surrounding page. Both callers
// resolve a local topic only. No user-supplied text becomes a command.
final _manualIndex = [
  for (final (topic, terms) in const [
    (
      'film',
      '保护膜|卡膜|卡片膜|卡套|银行卡.{0,5}膜|卡片.{0,5}膜|贴膜|贴回膜|覆膜|揭膜|撕膜|撕开.*膜|cardcover|cardfilm',
    ),
    ('gestures', '手势与反馈|快捷操作|操作反馈'),
    ('motion', '动效|动画|动态效果|减少动态|reducemotion'),
    ('haptics', '振动|震动|触感|触觉|振感|haptic'),
    ('dock', '底栏|底部导航|下方导航|导航栏|控件样式|图标下.*字|液态玻璃|青野|霜露|金穗|简约|dock'),
    ('pool', '水池|水面|水波|塞子'),
    ('widgetMoney', '(桌面|组件|部件).*(金额|隐藏|隐私|余额|看不到|显示钱)|(金额|余额).*(组件|桌面)'),
    ('widgets', '小组件|桌面组件|桌面部件|桌面挂件|widget'),
    (
      'lock',
      r'隐私与安全|^隐私(在哪.*|设置.*)?$|应用锁|密码锁|指纹|人脸|生物识别|自动锁|禁止截屏|不能截屏|无法截屏|防截屏|applock',
    ),
    (
      'hide',
      '金额隐私|眼睛|遮住金额|(隐藏|藏起|显示|打码|看不到).*(金额|余额|数字|钱)|(金额|余额).*(隐藏|显示|遮住|星号|可见)',
    ),
    ('theme', '深色|夜间模式|浅色|暗黑|暗色|跟随系统|主题|darkmode'),
    (
      'speechPack',
      '语音识别包|语音包|识别包|魔搭|modelscope|x-?asr|语音.*备用下载|voicepack|speechpack|speechrecognition',
    ),
    ('language', '语言|中文|英文|英语|english|language'),
    ('tiles', '小卡|价签|预算吊牌'),
    ('layout', '布局|界面布置|(概览|首页|报告).*(排序|模块|调整顺序|隐藏板块)|先看|默认.*(小票|汇总)|打开概览'),
    ('setup', '待设置|设置清单|待办清单|设置项'),
    ('guide', '新手|引导|演练|重新学习'),
    ('shortcut', '长按(直达|.{0,4}搜索)|搜索.{0,3}长按|快捷入口'),
    ('hold', '长按.{0,5}(加号|加键|加按钮)|加号.{0,5}长按|长按.*随手记'),
    ('quickAccount', '(随手记|快捷记账).*(付款|支付|账户|绑定)|(账户|支付方式).*(随手记|快捷记账)'),
    ('quick', '随手记|快捷记|快速记|记账模板|常用项目|常用消费|模板记账'),
    (paymentCaptureEnabled ? 'paymentSupplement' : 'screenshot', '截图补记|账单补记'),
    ('paymentPictures', '图片补识别|支付成功页.*(自动截图|会截图|读不到金额)|付款结果.*补识别'),
    ('capture', '语音[与和]图片|图片[与和]语音'),
    (
      'receiptCleanup',
      'receiptcleanup|(图片|截图|票据|照片|ocr).*(整理|多笔|拆分|端侧|模型|在线|本机|离线|去敏|隐私|上传|发送|外发|传输|服务商|api)|(整理|多笔|拆分|端侧|模型|在线|本机|离线|去敏).*(图片|截图|照片|ocr)',
    ),
    (
      'speechOnline',
      '在线整理|跟随助手|(语音|转写|录音).*(上传|发送|传输|外发|发出去)|上传录音|语音.*(在线|云端|单独|独立|服务商|接口|密钥|api|助手)|(在线|云端|单独|独立|助手).*语音',
    ),
    ('speech', '语音.*快速整理|快速整理.*语音|(语音|转写|录音).*(多笔|拆分)|(多笔|拆分).*语音'),
    ('receiptCleanup', '快速整理'),
    ('correction', '改文字|识别错|语音.*(改|编辑|校对|纠正|纠错)|转写.*(修改|编辑|校对|纠正|纠错)'),
    ('speech', '语音整理|转写后整理'),
    (
      'speechPack',
      '离线语音|离线识别|语音识别|语音模型|识别模型|语音转文字|听写|语音.*(离线|模型|导入|下载)|转写|asr',
    ),
    ('voice', '语音|说话|按住说|录音|麦克风|voice'),
    ('screenshot', '截图|截屏|识图记账|图片记账|识别图片|图片识别|账单识别|识别账单|ocr'),
    (
      'paymentConnection',
      '(支付通知|支付成功页|自动记账|通知使用权|无障碍|微信|支付宝|$_reviewApps).*(等待连接|已授权没反应|授权了没反应|授权了没用|已授权.*没连|断开连接|未连接|未启用)|等待连接.*(通知|支付)',
    ),
    (
      'stopBilling',
      '(取消|关闭|关掉|停止|暂停|退订).{0,10}(自动续费|自动扣款|自动扣费|代扣|订阅|周期账单)|(自动扣款|自动续费|自动扣费|订阅).{0,6}(取消|关闭|停止|暂停|关掉|退订)',
    ),
    ('reminder', '免打扰|同日合并|逐笔提醒|自动入账通知'),
    (
      'billing',
      '起始日期|开始记账|到期自动|自动(扣|记账).*(订阅|周期)|(订阅|周期|账单|计划).*自动(扣|入账|记账|记一笔)',
    ),
    ('automatic', '云闪付.*(逐笔|核对)'),
    ('paymentReview', '待确认|(自动记账|支付通知|支付成功页|$_reviewApps).*(核对|重复|处理)'),
    (paymentCaptureEnabled ? 'paymentMissed' : 'screenshot', _paymentMiss),
    (
      'automatic',
      '转账.*(识别|没反应|自动记|没记|没入账)|支付通知|支付成功页|通知记账|自动记账|自动入账|通知使用权|(微信|支付宝|$_reviewApps).*(通知|自动|识别)|购物应用',
    ),
    ('missingReminder', '收不到提醒|刷新提醒|省电限制|提醒.*(不响|没收到|失效|不准)|没有提醒|不提醒|没.*通知'),
    ('reminder', '账单提醒|到期提醒|提醒时间|扣款提醒|还款提醒|提醒|系统通知'),
    ('calendarMarks', '图例|绿点|空心圈|空圈|小圆点|圆圈|日历.*(标记|小字|数字|符号|圆点|颜色|小卡片)'),
    ('window', '滑动窗口|时间窗|自选|滚动区间|报告.*(区间|日期|时段|时间段)'),
    ('range', '选区|拖选|选日期范围|日期区间|日历.*(范围|区间|选段)'),
    ('ruler', '日期尺|时间尺|刻度|回到今天|返回今天|快速切换日期|跳到今天'),
    ('ticket', '小票|日票|票面|翻票|票据|翻页|每日一票'),
    ('weekStart', '(每?周|星期).*(起始|开始|起点|第一天)|周[日一]开头'),
    ('monthStart', '起算日|月.*(开始日|起始|第一天|起点|哪天开始)|发薪日|工资日|记账月'),
    ('exclude', '排除.*预算|预算.*排除|不(纳入|计入|计|算).*预算|预算外|不占预算'),
    (
      'budgetCycle',
      r'^预算$|预算与账期|概览显示|(切换|概览|显示).*预算|预算.*(切换|显示)|周预算.*月预算|月预算.*周预算',
    ),
    ('monthStart', '账期'),
    ('categoryBudget', '分类.{0,5}(预算|额度|限额)|(预算|限额).*分类|单项预算'),
    ('weekly', '周预算|周的预算|周限额'),
    ('distribution', '支出去向|支出分布|按(分类|商[户家])看|商户统计'),
    ('report', '报告|月报|周报|年报|统计|分析页|趋势线|预算线|饼图|环形图|支出趋势'),
    ('budget', '预算|每月限额'),
    ('merchants', '常用商[家户]|商[家户].*(排序|快捷|管理)|商家|商户'),
    ('bookSettings', '分类与模板|记账设置'),
    ('category', '分类|子类|二级菜单|类别'),
    ('calendar', '日历|月历|年历|月视图|日视图|年视图|年月日|双指缩放'),
    ('undoRefund', '(撤销|取消|解除).*(退款|关联)|退款.*(取消|撤销|解除)'),
    ('refund', '退款|退钱|退回账户|关联已有收入|退货'),
    ('transferFee', '手续费|实际到账|跨币种转账|转账.*(汇率|外币|跨币)'),
    ('transfer', '转账|转入|转出|汇款'),
    ('paid', '已扣|标记.*扣款|撤销.*(扣款|代扣)|扣错'),
    ('pause', '跳过.*(本期|一期|订阅|账单)|取消.*(订阅|周期|账单)|停扣|暂停订阅'),
    (
      'foreignBill',
      '(订阅|代扣|周期账单|扣款).*(汇率|外币|跨币|币种|不同币|人民币|日元|美元)|(外币|跨币|日元|美元|人民币|汇率).*(订阅|扣款|代扣|周期账单)',
    ),
    ('billIcon', '(账单|订阅|周期).*图标|图标.*(账单|订阅)'),
    ('interval', '按天重复|每隔|隔几天|间隔天数|重复周期'),
    (
      'convert',
      '整理提示词|复制提示词|格式转换|转换.*格式|agent.*(整理|转换).*(账单|流水)|(账单|流水).*agent.*(整理|转换)|copyimportprompt',
    ),
    ('import', '追加账单|选择流水文件|importdata|importentries'),
    ('newBill', '加账单|(新建|添加|新增|创建).*(周期账单|订阅|重复账单|计划)'),
    ('bills', '周期|订阅|[待代]扣|计划账单|定时记账|重复账单'),
    (
      'computerAccess',
      '信任.*电脑|记住.*电脑|连接时间|连接时长|单次连接|(电脑|局域网|mcp|agent).*(授权|访问范围|权限|配对|时长)',
    ),
    ('computer', '电脑|局域网|mcp|agent|连接指令'),
    ('cache', '图标缓存|缓存图标|缓存.*图标|图标.*缓存'),
    ('brands', '品牌图标|图标.*(下载|联网|缺失|不显示|加载|wifi)|(下载|联网|wifi).*图标|仅用wifi'),
    ('icon', '图标|在线搜图|搜图|logo|icon'),
    (
      'restore',
      '替换账本|恢复.*(备份|账本|数据)|备份.*恢复|导入(完整)?(账本|数据)?备份|导入完整账本|还原账本|还原数据|restorefrombackup',
    ),
    ('export', '导出|换机|迁移|存到文件'),
    ('import', '导入|csv|导入json'),
    ('backup', '备份|恢复点|数据安全'),
    ('sample', '(重置|补全|往年).*示例|示例.*(往年|补全|重置)'),
    ('books', '示例|演示账本|个人账本|自己的账本|切换.*账本|账本切换|换账本'),
    ('base', '本位币|默认币种|汇总币种|基础货币'),
    ('quotes', '手动.*(汇率|报价)|恢复在线报价|自定义汇率|修改汇率'),
    ('coins', '数字资产|虚拟币|数字货币|加密货币|比特币|btc|usdt'),
    ('rates', '汇率|币价|报价|币种|外币|折合'),
    ('updates', '更新|升级|新版本|开发版|稳定版|发布仓库|蓝奏云|国内镜像|提取码'),
    ('source', '版本|来源|关于|源码|开源|github|许可协议'),
    (
      'proposal',
      '(助手|ai).*(改账|记账|修改|删除|写入|编辑|代记)|修改需批准|改账权限|批准修改|改账.*(批准|确认|权限)',
    ),
    (
      'read',
      '始终允许|当前范围|仅这次|整个账本|每次.*(授权|同意|批准|确认|询问)|读取授权|读取范围|读取数据|免确认|重复授权|查看明细.*权限',
    ),
    ('privacy', '账本权限|助手权限|授权|只读|访问权限|ai.*(权限|隐私|数据)|助手.*(权限|隐私|数据)'),
    ('effort', '思考|推理强度|reasoning'),
    ('history', '对话记录|聊天记录|保留对话|历史对话|对话历史|清空对话|新对话|记忆'),
    ('model', '密钥|服务商|模型|deepseek|gemini|openai|api|自定义接口|服务地址'),
    ('assistant', '助手|ai问答|ai对话|本机问答|在线问答|智能问答|默认在线回答'),
    ('network', '联网|网络|推荐设置|上网|wifi'),
    ('cardFace', '卡面|自定义.*卡片|卡片.*背景'),
    ('stack', '卡堆|抽卡|卡.*(顺序|排序|拖动|切换|换位|抽出)|账户.*(排序|顺序)|排序.*(卡|账户)'),
    ('projection', '推演|余额预测|余额缺口|最低余额'),
    ('archive', '归档|(删除|移除).*(卡片|银行卡|账户)|账户.*删除'),
    ('addAccount', '添加账户|(新建|加|新增|绑定|创建).*(账户|银行卡|信用卡|储蓄卡|支付方式)|开户'),
    ('card', '卡组织|尾号|开户行|银行卡.*(修改|编辑)|卡号'),
    ('credit', '信用卡|还款日|信用额度'),
    ('balance', '调.*(余额|欠款)|余额.*(调|改|校对|不对|修正)|修正余额|修改余额|余额校准'),
    ('assets', '净资产|总资产|账户余额|余额'),
    ('wallet', '账户管理|管理账户|银行卡|钱包|账户|储蓄卡|支付方式'),
    ('newDebt', '欠款借出|添加欠款|新建欠款|记录欠款|记.*借[入出]|新增负债|添加负债'),
    ('receivable', '别人欠我|垫付|代垫|报销|借出|应收|收回|催收'),
    ('debt', '欠款|借入|分期|贷款|还款|还钱|负债'),
    ('draft', '草稿|接着填|误触返回|未保存'),
    ('repeat', '再记一笔|复制.*(账单|记录|流水)|记一笔相同'),
    ('delete', '(删除|删掉|移除).*(记录|支出|收入|交易|流水|账单|一笔|账目)|删账|误删'),
    ('edit', '编辑|改账|修改.*(记录|支出|收入|交易|流水|账单|金额|一笔|账目)|记错|改错'),
    ('note', '备注|附言'),
    ('dateOnly', '只记日期|仅日期|不记时间|不要时间|关闭记账时间|省略时间|不用(具体)?时间'),
    ('date', '补记|日期|时间选择|记账时间|交易时间'),
    ('income', '记收入|记录收入|记一笔收入|收款账户|工资收入'),
    ('game', '游戏充值|游戏月卡|氪金'),
    ('entry', '记支出|记一笔|记账|记消费|新增支出|加号'),
    ('entries', '流水|交易记录|账单明细|所有账单'),
    ('suggestions', r'洞察|管理建议|建议类型|显示建议|设置建议|关闭建议|打开建议|开启建议|建议在哪|建议设置|^建议$'),
    ('search', '搜索|找一笔|找账'),
    ('settings', r'全部设置|设置入口|设置在哪|打开设置|^设置$'),
    ('appearance', '外观'),
  ])
    (topic, RegExp(terms)),
];

final _guidance = RegExp(
  r'关闭|打开|开启|关掉|去掉|不想|怎么|怎样|如何|在哪|哪[里儿]|找不到|没反应|没(有)?自动(扣|记|入账)|入口|设置|开关|用法|使用|方法|教程|操作|说明|流程|指引|功能|什么意思|代表什么|表示什么|支持|能否|可以.*吗|上传|发送什么|传输什么|发出去|要.*(授权|确认|批准)吗|能不能|可不可以|为什么.*(不了|不到|不显示|不能)|如何关闭|怎样开启|how|where|help',
);
final _ledgerQuery = RegExp(
  r'(买了|吃了)(什么|啥|哪些)|在哪[里儿](买了|吃了|消费|付了)|(预算|收支|支出|收入|花费|余额|净资产|账单|消费|流水)(现在|目前|用得|使用)?(如何|怎么样|怎样|使用情况|进度|情况)(了|呢|呀|啊)?$|多少|几笔|几次|几块|几元|花在哪|花到哪|哪.*(花|消费|支出).*(多|少|高|低)|还剩|剩下|剩余|够不够|超支了|收支情况|花了|赚了|省了|欠了|我的.*(趋势|明细|占比)|画成.*图|哪些.*(账|扣|支出|收入|订阅)|什么时候.*(扣|还款)|(?:查询|查查|查一下|列出|生成|画|分析|统计).*(本月|这个月|今天|上月|今年|支出|收入|账单|流水|余额)|给我.*建议',
);
final _write = RegExp(
  r'^(请|麻烦)?(帮我|给我|替我|帮忙)?(把.+(改|调|删|关|打|设置|加|记|转|设成)|删(除|掉)?(今天|昨天|这|那|我)|记下|记了|改成|改为)|^.*(帮我|替我|给我)(记|改|删|转|还|收|算|查|新增|添加|设置|调|开|关)|[0-9一二两三四五六七八九十]+[元块￥¥]|(预算|支出|收入|转账|还款|记一笔|设为|调为|调成|改成|改为|退款|余额)\D{0,5}\d',
);
final _separators = RegExp(r'[\s、，。！？：；“”「」【】.,!?:;/_()（）-]+');

/// Local chat needs an explicit question about using Ledger. A bare feature
/// name (e.g. 预算) can be an ordinary request to check the current book.
String? localGuide(String text) => _findLedgerGuide(text, chat: true);

/// A tool may send only the feature name. The result is an index into the
/// local manual, never an executable command or a free-form destination.
String? searchLedgerHelp(String text) => _findLedgerGuide(text, chat: false);

String? _findLedgerGuide(String text, {required bool chat}) {
  if (text.isEmpty || text.length > 240) return null;
  final q = text.toLowerCase().replaceAll(_separators, '');
  if (q.isEmpty ||
      (chat && !_guidance.hasMatch(q) && !_paymentHelpRequest.hasMatch(q))) {
    return null;
  }
  if (_ledgerQuery.hasMatch(q) || _write.hasMatch(q)) return null;
  for (final (topic, pattern) in _manualIndex) {
    // Disabled topics must not fall through to broad matches such as “记账”.
    if (pattern.hasMatch(q)) {
      return ledgerHelp.containsKey(topic) ? topic : null;
    }
  }
  return null;
}
