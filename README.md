# 姿态教练 · HarmonyOS

面向 HarmonyOS 手机的原生运动姿态教练，支持网球、高尔夫和健身动作。视频在设备端处理；内置教练只接收动作和测量文本，不上传原始视频。报告保存在本机。

> **V2.0 开发中**：当前工作区正在实现视觉优先的纠错报告；构建、真机回归与正式发布验证完成前，不代表已发布版本。

## 功能

- 设备端视频姿态分析与动作测量
- 离线标准动作指导
- 内置 AI 教练每日免费分析 5 个视频
- 可配置自有模型接口和 API Key
- 本地报告历史、报告视频播放及浅色/深色主题
- 独立中转服务管理上游模型密钥与匿名安装额度

## 工程结构

- `PoseCoach/` — HarmonyOS 原生应用源码（ArkTS/ArkUI）
- `relay/` — Node.js 教练中转服务及自动化测试
- [`PRIVACY_POLICY_DRAFT.md`](PRIVACY_POLICY_DRAFT.md) — 上架前需补齐主体、服务商及联系方式的隐私政策草稿
- [`RELEASE_SIGNING_GUIDE.md`](RELEASE_SIGNING_GUIDE.md) — 正式发布证书、Profile 与签名配置清单
- [`RESOURCE_CAPACITY_REPORT.md`](RESOURCE_CAPACITY_REPORT.md) — 服务器资源和模型成本估算（条件性示例）

签名文件、安装包、本地录像/截图和视频测试素材不会提交。测试视频及演示截图可能涉及第三方素材、隐私或单独授权；需要时请使用自行拍摄且已获授权的素材。

## 构建应用

使用 DevEco Studio 打开 `PoseCoach/`，完成项目同步后选择 `entry` 模块构建 HAP。需要与源码中声明的 HarmonyOS SDK、Node.js/Hvigor 环境兼容的 DevEco Studio。

应用的默认中转地址配置位于：

`PoseCoach/entry/src/main/resources/rawfile/coach_default.json`

当前示例配置指向项目维护的中转服务。部署自己的中转服务时，可改为自己的 HTTPS 地址；不要在客户端或仓库中写入上游模型密钥。用户填写的自有 API Key 由 App 本地保存。

正式发布前请阅读 [`RELEASE_SIGNING_GUIDE.md`](RELEASE_SIGNING_GUIDE.md)，并确认隐私政策草稿中的待填写项已由运营主体确认后发布。

## 运行和测试中转服务

要求 Node.js 18 或更高版本。具体环境变量和 API 见 [`relay/README.md`](relay/README.md)。

```sh
cd relay
npm test
```

运行前请设置服务端环境变量 `UPSTREAM_API_KEY`。不要提交真实密钥、`.env` 文件或额度数据文件。

## 隐私与部署说明

视频分析在设备端进行；请求中仅发送运动类型、动作及设备端测量文本。中转服务使用匿名安装标识统计每日免费额度。匿名标识可因卸载、清除数据或更换设备而变化；该方式不是账号级防刷或付费权益系统。生产部署前请自行评估滥用防护、账号权益、隐私政策、数据留存与应用市场要求。

## 版本与状态

V1.0 源码存档已公开；V2.0 目前仍在开发验证中。真实视频从选择到完整报告的端到端回归仍需使用获授权的测试视频验证；不要将接口冒烟测试视为完整视频流程测试。

## 许可证

本项目采用 MIT 许可证，详见 [`LICENSE`](LICENSE)。该许可不替代第三方素材、商标或服务的单独授权。
