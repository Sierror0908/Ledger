# ChatGPT 账号登录预览

本分支在 Android 端实现 OpenAI 的[开源、本机运行应用流程](https://developers.openai.com/siwc/token-sharing-open-source)。Ledger 在手机上完成授权码交换和模型请求。无需配置 API Key、客户端密钥或代理。原有 API 密钥保留在独立存储项中，切换服务商后仍可使用。

## 在测试设备上体验

1. 核对包名。普通本地构建为 `dev.sierror.ledger`，正式版为 `dev.sierror.ledger.stable`。同包名的开发版可能已有账本，请用空白测试设备或独立 Android 用户。无需卸载原版。
2. 在示例账本中进入「设置 → AI 助手 → 使用 ChatGPT 账号登录」，点「Continue with ChatGPT」，按提示允许助手联网。在系统浏览器检查地址为 `auth.openai.com`，选择账号和工作区，审阅授权。看到回调页面后返回 Ledger。
3. 确认使用套餐并从当前账号的列表中选择模型。可用模型、额度和点数由 OpenAI 决定。用「请只回复你好」测试基础问答，再问「这个月花了多少」，先拒绝读取，再重试并选择「仅这次」。登录本身不授权读取账本，不会自动开启语音或图片整理。
4. 在「ChatGPT 账号」中切换注册、重新授权或退出。在「管理用量」中检查额度。若达到限额，当前进程暂停该账号的推理请求，请检查用量后再点「恢复请求」。没有权限时不会改用其他密钥发起付费请求。
5. 切换回原有服务商，确认密钥和模型仍在。登录、切换工作区、退出、重启和令牌到期后分别验证账本授权。使用虚构数据，不要粘贴或分享回调地址、令牌、授权页截图或真实账目。

## 接入范围

- [开源动态注册](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)使用系统浏览器和临时的 `http://127.0.0.1:<port>/auth/callback`。首次使用官方注册入口 `dynamic_agent_client`，应用名为 Ledger。换码只使用返回的客户端 ID。后续按已验证的账号和注册 ID 复用注册，每次生成新的 state、nonce 和 S256 PKCE 参数。回调仅在本机有效，最长等待五分钟。浏览器拦截回环、系统回收进程或回调超时都需要重新发起登录。
- [常规 Android 身份登录](https://developers.openai.com/siwc/native-mobile)需要标准 OAuth 应用审核、公共客户端和精确注册的 HTTPS App Link，或使用网站后端。它与开源应用动态注册的回调要求不同。本分支没有申请这种审核，也没有把 App Link 或自定义 scheme 混入动态注册。OpenAI 未在开源指南中单独保证 Android 兼容性。分发前应由维护者确认适用资格并在目标系统上实测。付费或远程托管版本需另向 OpenAI 确认。
- 登录请求包含 `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`。通过 OpenAI 发布的 JWKS 验证 ID 令牌的 RS256 签名、签发者、受众、有效期和 nonce。依据令牌响应中的实际权限判断能否使用套餐。参见[账号与会话](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions)和[用量与错误处理](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)。
- [模型列表和推理](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)仅使用 `https://api.openai.com/v1/models` 与 `https://api.openai.com/v1/responses`。列表按服务端顺序展示可见模型名，请求传 slug。按[预览限制](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)只传必要的文本输入和指令，设置 `store=false` 与 `stream=true`，不传后台任务、温度、历史响应 ID 或托管工具。查账后的自然语言回答可逐段预览。规划、整理和账务操作只消费收到 `response.completed` 的完整结果。

## 离线验证

在 `app` 目录运行以下命令。测试使用临时回环监听器、虚构令牌、模拟 OpenAI HTTP 响应及模拟安全存储。JVM 测试另用临时 RSA 密钥验证签名。浏览器回跳、真实账号资格、硬件密钥库和服务端额度仍须设备验证。

```powershell
flutter test --no-pub test/chatgpt_protocol_test.dart test/chatgpt_integration_test.dart test/classic_services_test.dart
pwsh -NoProfile -File mobile.ps1 schedule -Offline
```

首次运行 JVM 测试前，按[构建说明](build.md)编译 APK，以准备项目原有的语音依赖。
