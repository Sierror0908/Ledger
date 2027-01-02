part of 'services.dart';

/// Also selects the native services in android/app/build.gradle.kts.
/// Scheduled bills and importing screenshots are independent of this switch.
const paymentCaptureEnabled = bool.fromEnvironment('LEDGER_PAYMENT_CAPTURE');

/// Shared destinations for Settings, Search and links in the local manual.
/// Keep a distinct command only where search needs more context than the row.
enum SettingPage {
  setup('待设置项', '清单 忽略 暂缓 恢复提醒 Setup checklist'),
  book('分类', '分类管理 二级分类 子类 类别 Categories'),
  merchants('常用商家', '商户 快捷 排序 添加 删除 商家排序 Merchants'),
  templates('随手记', '模板 快捷模板 常用项目 快捷记账 Quick add', command: '管理随手记'),
  dateOnly('只记日期', '记账时间 仅日期 不记时间 时分 Date only Time of entry'),
  recurring(
    '周期账单',
    '按月 计划 代扣账单 待扣 代扣 订阅 到期自动记一笔 到期自动记账 开始记账 起始日期 Recurring bills',
  ),
  gestures(
    '手势与反馈',
    '快捷操作 长按直达 长按加号 长按搜索 触感 振动 震动反馈 减弱动效 手势动画 Shortcuts Motion Haptics',
  ),
  budget('预算', '预算与账期 概览显示 每月预算 每周预算 分类预算 账期 每周起始日 月报起始日 发薪日'),
  payments(
    '自动记账',
    '微信支付 转账 支付宝 云闪付 购物应用 京东 美团 美团外卖 拼多多 淘宝 淘宝闪购 饿了么 通知记账 支付通知记账 无障碍 支付成功页 自动入账 待确认 截图补记 账单补记 最近识别 Payment alerts Payment capture Bill details Add screenshot UnionPay Shopping apps JD Meituan Pinduoduo Taobao Ele.me',
  ),
  cleanup('语音与图片', '语音和图片 图片与语音 图片和语音 快速整理 在线整理 端侧模型 本地模型 Qwen3'),
  speech('语音整理', '语音识别包 语音包 魔搭 录音 听写 语音记账 转写后整理 本机转写 Speech pack Voice'),
  receipt('图片整理', '图片识别设置 截图整理 照片整理 票据整理 OCR Receipt cleanup Images'),
  reminders(
    '账单提醒',
    '通知 权限 系统通知 后台运行 默认提前时间 发送测试通知 到期提醒 免打扰 逐笔提醒 同日合并 自动入账通知 Notifications Quiet hours',
  ),
  rates(
    '汇率',
    '币种与汇率 汇率 币种 外币 折合 本位币 手动报价 报价来源 数字资产 CoinGecko 密钥 ExchangeRate-API 立即更新报价 手动更新 汇率来源 Rate sources Refresh now Crypto',
    command: '汇率与币价',
  ),
  data(
    '数据与备份',
    '本机备份 自动备份 备份频率 加密备份 每日备份 每周备份 每月备份 从备份恢复 替换账本 还原 导出数据 导入数据 导入账单 导入流水 追加账单 选择流水文件 复制整理提示词 Agent Excel XLSX CSV JSON Import data Import entries Copy import prompt Restore from backup',
  ),
  layout(
    '布局',
    '界面布置 概览布局 首页布局 报告布局 编辑布局 显示 隐藏 排序 小卡 预算吊牌 今日价签 小票 汇总 建议 桌面组件 小组件',
    command: '页面布局',
  ),
  appearance('外观', '深色 浅色 暗色 黑暗模式 主题 日历水池 控件样式 底栏 简约 液态玻璃 青野 霜露 金穗'),
  language('语言', 'English 中文 language'),
  lock(
    '隐私',
    '应用锁 安全 隐藏金额 卡片保护膜 卡膜 指纹 生物识别 锁定 Privacy & security',
    command: '应用锁',
  ),
  network(
    '联网',
    '网络 隐私 访问权限 使用推荐设置 品牌图标下载 图标缓存 在线搜图 仅 Wi-Fi 下载 允许 AI 联网 自动检查更新 自动更新报价 数字资产报价 法币汇率 Icon cache Updates',
  ),
  assistant(
    'AI 助手',
    'AI API 密钥 服务商 思考强度 账本权限 默认在线回答 保留对话 始终允许读取 对话历史 DeepSeek Gemini 模型',
    command: '助手设置',
  ),
  computer('连接电脑', '电脑助手 局域网 MCP Agent 整理账单'),
  guide('使用引导', '教程 新手 第一次 演示 操作入门 Guide Tour'),
  sample('示例账本', '切换 个人账本 重置示例账本 补全往年示例 Sample Demo'),
  about(
    '关于',
    '关于 升级 更新 检查更新 更新渠道 更新来源 稳定版 开发版 下载新版 国内镜像 蓝奏云 提取码 项目源码 开源许可 GitHub 发布仓库 Release',
    command: '版本与来源',
  );

  const SettingPage(this.title, this.keywords, {String? command})
    : command = command ?? title;

  final String title, keywords, command;
  bool get enabled => this != payments || paymentCaptureEnabled;
  static Iterable<SettingPage> get available => values.where((p) => p.enabled);

  String get path => switch (this) {
    speech || receipt => '设置 → ${cleanup.title} → $title',
    merchants => '${book.path} → 支出 → $title',
    recurring => '搜索 → $title',
    _ => '设置 → $title',
  };
}

// Old labels resolve exactly, both here and in saved shortcuts. A substring
// like “模板” should only lead to templates, not the former parent screen.
const previousSettingNames = <String, SettingPage>{
  '记账设置': SettingPage.book,
  '预算与账期': SettingPage.budget,
  '币种与汇率': SettingPage.rates,
  '分类与模板': SettingPage.book,
  '支付自动记账': SettingPage.payments,
  '通知与提醒': SettingPage.reminders,
  '隐私与安全': SettingPage.lock,
};

/// Ordered by what the person wants to change. A group is a heading, never a
/// navigation step. Only targeted shortcuts should mark a cleanup tool seen.
const settingSections = <(String, List<SettingPage>)>[
  (
    '记账',
    [
      SettingPage.book,
      if (paymentCaptureEnabled) SettingPage.payments,
      SettingPage.cleanup,
      SettingPage.templates,
      SettingPage.dateOnly,
    ],
  ),
  (
    '账本',
    [
      SettingPage.budget,
      SettingPage.rates,
      SettingPage.reminders,
      SettingPage.data,
      SettingPage.lock,
    ],
  ),
  (
    '个性化',
    [
      SettingPage.appearance,
      SettingPage.layout,
      SettingPage.gestures,
      SettingPage.language,
    ],
  ),
  ('服务', [SettingPage.network, SettingPage.assistant, SettingPage.computer]),
  ('', [SettingPage.guide, SettingPage.sample, SettingPage.about]),
];

/// Filter the menu itself. A specific OCR search lands on the image panel,
/// while the normal menu lists the combined page only once.
List<(String, List<SettingPage>)> filteredSettings(
  String input, {
  required bool showSetup,
  bool allowSetup = true,
  required String Function(String) translate,
}) {
  String compact(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s·\-]'), '');
  final query = compact(input);
  if (query.isNotEmpty) {
    for (final entry in previousSettingNames.entries) {
      if (!entry.value.enabled) continue;
      if (compact(entry.key) == query ||
          compact(translate(entry.key)) == query) {
        return [
          ('', [entry.value]),
        ];
      }
    }
    for (final page in SettingPage.available) {
      if (page == SettingPage.setup && !allowSetup) continue;
      if (compact(page.title) == query ||
          compact(translate(page.title)) == query) {
        return [
          ('', [page]),
        ];
      }
    }
  }
  bool matches(SettingPage page) => [
    page.title,
    translate(page.title),
    if (page.command != page.title) ...[page.command, translate(page.command)],
    page.keywords,
  ].any((term) => compact(term).contains(query));
  final result = <(String, List<SettingPage>)>[];
  if (allowSetup &&
      (showSetup || query.isNotEmpty) &&
      matches(SettingPage.setup)) {
    result.add(('', [SettingPage.setup]));
  }
  for (final (group, pages) in settingSections) {
    if (query.isEmpty ||
        compact('$group ${translate(group)}').contains(query)) {
      result.add((group, pages));
      continue;
    }
    final filtered = <SettingPage>[];
    for (final page in pages) {
      if (page == SettingPage.cleanup) {
        final voice = matches(SettingPage.speech);
        final image = matches(SettingPage.receipt);
        if (voice && !image) {
          filtered.add(SettingPage.speech);
        } else if (image && !voice) {
          filtered.add(SettingPage.receipt);
        } else if (voice || matches(page)) {
          filtered.add(page);
        }
      } else if (matches(page)) {
        filtered.add(page);
      }
    }
    if (filtered.isNotEmpty) result.add((group, filtered));
  }
  // Keep shortcuts to nested and moved screens when searching, without
  // duplicating day-to-day actions in the preferences list.
  if (query.isNotEmpty) {
    final links = [
      SettingPage.merchants,
      SettingPage.recurring,
    ].where(matches).toList();
    if (links.isNotEmpty) result.add(('', links));
  }
  return result;
}
