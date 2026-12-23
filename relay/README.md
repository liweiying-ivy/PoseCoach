# 姿态教练中转服务

Node.js 中转服务保存上游模型 API Key；鸿蒙 App 只发送运动类型、动作和设备端测量文本，不上传原始视频。服务按匿名安装标识统计北京时间每日免费次数。

## 本地运行

要求 Node.js 18 或更高版本，无第三方运行时依赖。

```powershell
$env:UPSTREAM_API_KEY = "替换为上游服务的 API Key"
$env:PORT = "8787"
$env:DATA_FILE = "./data/quota.json"
node server.mjs
```

Linux/macOS:

```sh
UPSTREAM_API_KEY='替换为上游服务的 API Key' PORT=8787 DATA_FILE=./data/quota.json node server.mjs
```

`.env.example` 列出配置项。服务本身不读取 `.env` 文件；部署时通过服务管理器、容器 Secret 或进程环境变量注入密钥，切勿提交真实 `.env`。

## 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `HOST` | `0.0.0.0` | 监听地址 |
| `PORT` | `8787` | 服务端口 |
| `UPSTREAM_BASE_URL` | `https://qweapi.com/v1` | OpenAI 兼容上游 API 根地址 |
| `UPSTREAM_API_KEY` | 无 | 必填；只保存在服务端 |
| `UPSTREAM_MODEL` | `gpt-5.6-sol` | 上游模型名 |
| `DAILY_FREE_LIMIT` | `5` | 每个匿名安装标识的每日免费分析视频数（默认每天 5 个） |
| `DATA_FILE` | `./data/quota.json` | 当日额度文件；需持久化并备份 |
| `UPSTREAM_TIMEOUT_MS` | `90000` | 上游调用超时 |
| `MAX_REQUESTS_PER_MINUTE_PER_IP` | `30` | 每 IP 每分钟请求上限；设为 `0` 可关闭 |

## API

除 `/healthz` 外，请求必须带 `X-Device-Id`，值为 8–128 位字母、数字、点、下划线、冒号或连字符。

### `GET /healthz`

健康检查，不需要设备标识。成功返回 `200 {"ok":true,...}`。

### `GET /v1/quota`

查询额度。成功返回 `200 {"quota":{"date":"YYYY-MM-DD","used":0,"limit":5,"remaining":5}}`。

```sh
curl -sS -H 'X-Device-Id: example-device-0001' https://YOUR_HOST/v1/quota
```

### `POST /v1/coach`

请求 JSON：

```json
{
  "sport": "golf",
  "action": "swing",
  "metricsText": "设备端测量文本"
}
```

成功返回 `200 {"report":{...},"quota":{...}}`。报告包含 `score/summary/strengths/issues/drills/disclaimer`，其中 `issues` 为 V2 短句结构：`title`（部位或要点）、`problem`（一句问题）、`fix`（一句纠正建议）、`detail`（合并说明，兼容旧版）、`joints`（重点关节名，供界面圈出）和 `timeMs`；模型只返回旧版 `detail` 时服务端会自动拆分。额度耗尽返回 `429 quota_exhausted`；上游失败返回 `502 upstream_failed` 且不扣次数；其他错误包括 `400`（请求无效）、`413`（请求体超过 64 KiB）、`429 rate_limited` 和 `503 not_configured`。每次成功调用会在服务日志中记录字符数与上游返回的 `usage`（若上游提供），用于核算成本，不记录测量文本原文。

```sh
curl -sS -X POST 'https://YOUR_HOST/v1/coach' \
  -H 'Content-Type: application/json' \
  -H 'X-Device-Id: example-device-0001' \
  --data '{"sport":"golf","action":"swing","metricsText":"检出率：100%；仅用于部署冒烟测试"}'
```

## Linux 服务器部署建议

1. 安装受支持的 Node.js 18+，创建仅用于服务的系统用户和独立目录；不要长期以 root 运行 Node 服务。
2. 上传 `server.mjs`、`package.json`，设置仅服务进程可读的 `UPSTREAM_API_KEY`、`DATA_FILE` 和其他环境变量。
3. 用 systemd、容器编排或其他服务管理器保持进程运行；把额度文件放在持久化磁盘并设置定期备份、恢复演练和文件权限。
4. 在 Nginx/Caddy 上配置正式域名和有效 TLS 证书，将 HTTPS 请求反向代理到 `127.0.0.1:8787`；只对外开放必要端口。不要把上游 Key 放在反向代理配置、客户端或仓库中。
5. 先验证 `https://YOUR_HOST/healthz`，再按上面的 curl 示例验证额度查询和一次真实上游调用。

反向代理只应信任自己控制的代理写入的转发头；当前按 IP 限流实现读取 `X-Forwarded-For`，若服务端口可被公网直接访问，客户端可能伪造该头。生产网络应让 Node 端口仅允许本机/代理访问，或改为从可信代理连接信息取 IP。

## 额度身份、隐私与后续工作

当前 App 首次启动生成随机安装 UUID；服务端只保存该 UUID 的 SHA-256 截断哈希，不保存原始设备标识。卸载重装、清除 App 数据或更换设备可能重新获得匿名额度，因此这不是防刷或账号级权益系统。公开运营前应增加服务端滥用防护。

App 在本地处理视频，只向模型中转服务发送骨骼测量文本和动作信息。正式上线仍需补齐隐私政策、额度规则说明、数据留存策略及应用市场要求。
