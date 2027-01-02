part of 'main.dart';

const _accountVault = 'oauth:chatgpt.v1';
const _usageUrl = 'https://chatgpt.com/settings/usage';
final _chatGpt = ChatGptAccounts(
  read: () => accessKey<String>(_accountVault, 'read'),
  write: (value) async =>
      await accessKey<bool>(_accountVault, 'write', value) == true,
  browser: (uri) async =>
      await device.invokeMethod<bool>('chatgptBrowser', uri.toString()) == true,
  verify: (fields) async =>
      await device.invokeMethod<bool>('chatgptSignature', fields) == true,
);

extension _ChatGptSettings on _OverviewState {
  Future<bool> _hasCredential(AiDestination target) async {
    if (!target.usesPlan) return savedKey(target.root);
    try {
      return (await _chatGpt.accounts()).any(
        (a) => a.binding == target.binding && a.eligible,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _choosePlanModel(String binding, {bool enable = false}) async {
    final prior = online.assistant;
    if (!await allow(Online.chat) || !mounted || prior != online.assistant) {
      return;
    }
    final options = await online.planModels(binding);
    if (!mounted || prior != online.assistant) return;
    final model = await choice<String>(
      'ChatGPT · 选择模型',
      [for (final m in options) (m.slug, m.label)],
      current: prior.usesPlan && prior.binding == binding ? prior.model : null,
    );
    if (!mounted ||
        model == null ||
        prior != online.assistant ||
        !online.enabled(Online.chat)) {
      return;
    }
    final selected = options.firstWhere((m) => m.slug == model);
    change(() {
      prefs['chatgpt.binding'] = binding;
      prefs['model.chatgpt'] = model;
      prefs['chatgpt.display'] = selected.label;
      prefs['provider'] = 'chatgpt';
      if (enable) prefs['respondOnline'] = true;
    });
    if (!await persist(settingsOnly: true) && mounted) notice('配置未保存，重启后请重新选择');
  }

  Future<void> _manageChatGpt(
    BuildContext screen,
    void Function(bool) waiting,
  ) async {
    bool current() => mounted && screen.mounted;
    final en = screen.english;
    final records = await _chatGpt.accounts();
    if (!current()) return;
    final active = online.assistant;
    final selected = await serviceSheet<String>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          serviceTitle(en ? 'ChatGPT account · Preview' : 'ChatGPT 账号 · 预览'),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              en
                  ? 'Uses the official open-source flow in your browser. Android loopback callbacks may fail. Eligible requests use your plan or credits. Signing in sends no ledger data.'
                  : '使用 OpenAI 开源应用授权流程。部分 Android 浏览器可能无法回到本机。符合条件的请求消耗套餐额度或点数。登录不会发送账本。',
              style: type(14, color: ctx.secondary, height: 1.45),
            ),
          ),
          for (final a in records)
            _ChoiceItem(
              a.label,
              !a.signedIn
                  ? (en ? 'Signed out' : '已退出')
                  : a.eligible
                  ? (en ? 'Signed in' : '已登录')
                  : (en ? 'Plan access not granted' : '未获套餐权限'),
              active.usesPlan && active.binding == a.binding,
              () => Navigator.pop(ctx, a.binding),
            ),
          _ServiceRow(
            'Continue with ChatGPT',
            () => Navigator.pop(ctx, 'new'),
            icon: Icons.login_rounded,
            key: const Key('chatgpt-login'),
          ),
          _ServiceRow(
            en ? 'Manage usage' : '管理用量',
            () => sourcePage(_usageUrl),
            icon: Icons.open_in_new,
          ),
        ],
      ),
    );
    if (selected == null || !current()) return;
    final account = records.where((a) => a.binding == selected).firstOrNull;
    var binding = selected;
    if (account != null && account.signedIn) {
      final decision = await choice<String>(account.label, [
        if (account.eligible)
          (
            'use',
            en ? 'Use ChatGPT plan and choose model' : '使用 ChatGPT 套餐并选择模型',
          ),
        ('login', en ? 'Sign in again' : '重新授权'),
        ('logout', en ? 'Sign out' : '退出登录'),
      ]);
      if (!current() || decision == null) return;
      if (decision == 'logout') {
        if (prefs['chatgpt.binding'] == binding) {
          change(() {
            if (online.assistant.usesPlan) prefs['respondOnline'] = false;
            prefs.remove('chatgpt.binding');
            prefs.remove('model.chatgpt');
            prefs.remove('chatgpt.display');
          });
          unawaited(persist(settingsOnly: true));
        }
        final revoked = await _chatGpt.logout(binding);
        if (current()) {
          notice(
            revoked
                ? (en ? 'Signed out' : '已退出登录')
                : (en
                      ? 'Signed out locally. Disconnect in ChatGPT settings.'
                      : '已在本机退出，未确认远端撤销，请在 ChatGPT 设置中断开连接'),
          );
        }
        return;
      }
      if (decision == 'use') return _choosePlanModel(binding, enable: true);
    }
    if (!await allow(Online.chat) || !current()) return;
    waiting(true);
    try {
      binding = await _chatGpt.login(
        existing: account?.binding,
        check: () {
          if (!current() || !online.enabled(Online.chat)) {
            throw const ServiceCancelled();
          }
        },
      );
    } finally {
      if (current()) waiting(false);
    }
    if (!current()) return;
    final logged = (await _chatGpt.accounts()).firstWhere(
      (a) => a.binding == binding,
    );
    if (!current()) return;
    if (!logged.eligible) {
      notice(
        en ? 'Signed in without ChatGPT plan access' : '已登录，未获得 ChatGPT 套餐权限',
      );
      return;
    }
    if (!await confirmAction(
          en ? 'Use ChatGPT plan?' : '使用 ChatGPT 套餐？',
          en
              ? 'Online replies will use this account’s plan or credits. Manage usage in ChatGPT settings. Ledger access requires separate consent.'
              : '在线回答将使用 ${logged.label} 的套餐额度或点数。可在 ChatGPT 设置中管理用量。读取账本仍需单独授权。',
          action: en ? 'Choose model' : '选择模型',
        ) ||
        !current()) {
      return;
    }
    await _choosePlanModel(binding, enable: true);
  }
}
