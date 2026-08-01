# 🛰️ DeepSeek 托盘监控

> Windows 10 系统托盘里的 DeepSeek API 服务状态 & 余额监控小工具

![Windows](https://img.shields.io/badge/Windows%2010-0078D6?logo=windows&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell%205.1+-5391FE?logo=powershell&logoColor=white)
![Zero Dependency](https://img.shields.io/badge/Zero%20Dependency-Yes-brightgreen)
![DeepSeek](https://img.shields.io/badge/DeepSeek%20API-v2-4D6BFE)
![License](https://img.shields.io/badge/License-MIT-green)

不需要安装 Python、Node 或任何第三方库——**系统自带的 PowerShell 就能跑**。

---

## ✨ 功能特性

- 🟢🔴 托盘图标实时显示服务状态，鼠标悬停即可看到余额与模型信息
- 💰 监控 DeepSeek 账户余额（赠送 / 充值明细）
- 🔔 状态变化自动弹系统通知（服务异常、恢复正常、余额低于阈值）
- ⏱️ 可自定义检查间隔（默认每 60 秒一次）
- 🚀 支持开机自启（一键开关，写入当前用户注册表）
- 📝 运行日志自动记录在 `logs/` 目录

## 🎨 状态图标

| 图标 | 状态 | 含义 |
| :---: | :--- | :--- |
| 🟢 | 正常 | 服务可用，余额充足 |
| 🟡 | 预警 | 服务正常，但余额低于阈值（默认 ¥10） |
| 🔴 | 异常 | 接口请求失败（网络问题 / Key 无效 / DeepSeek 服务故障） |

## 🚀 快速开始

```powershell
# 1. 克隆仓库
git clone https://github.com/linnin233/deepseek-monitor.git
cd deepseek-monitor

# 2. 复制示例配置并填入你的 API Key
Copy-Item config.example.json config.json
notepad config.json

# 3. 双击 start-monitor.bat 启动
```

启动后右下角托盘会出现一个带 **D** 字的圆点图标。

## ⚙️ 配置说明

配置文件为 `config.json`（已加入 `.gitignore`，不会上传到 GitHub）：

| 字段 | 类型 | 说明 | 默认值 |
| --- | --- | --- | --- |
| `api_key` | string | 你的 DeepSeek API Key | 无（必填） |
| `api_base` | string | API 地址 | `https://api.deepseek.com` |
| `poll_interval_seconds` | int | 检查间隔（秒） | `60` |
| `low_balance_threshold` | number | 余额预警阈值（按账户币种） | `10.0` |

修改配置后重新启动程序即可生效。

## 🖱️ 右键菜单

| 菜单项 | 功能 |
| --- | --- |
| 立即刷新 | 手动触发一次状态检查 |
| 显示余额详情 | 弹通知显示赠送 / 充值余额明细 |
| 开机自启 | 开关开机自动启动（当前用户） |
| 打开 DeepSeek 控制台 | 跳转到 [platform.deepseek.com](https://platform.deepseek.com) |
| 退出 | 退出监控（不卸载） |

## 🗂️ 项目结构

```text
deepseek-monitor/
├── deepseek-monitor.ps1   # 主程序（纯 PowerShell）
├── start-monitor.bat      # 一键启动脚本
├── config.example.json    # 配置模板
├── config.json            # 你的配置（.gitignore 排除，不入库）
├── README.md
└── logs/                  # 运行日志（自动生成，不入库）
```

## 🔄 工作原理

```mermaid
flowchart LR
    A[托盘程序每 60 秒检查] --> B[GET /user/balance]
    A --> C[GET /models]
    B --> D{请求成功?}
    C --> D
    D -- 是 --> E[更新图标与提示<br/>余额充足=绿 / 余额偏低=黄]
    D -- 否 --> F[图标变红<br/>记录错误日志]
    E --> G[状态变化时弹系统通知]
    F --> G
```

## 🔒 安全说明

- `config.json` 保存你的 API Key，**已被 `.gitignore` 排除，不会进入 Git 仓库**
- 请勿把 `config.json` 或 Key 分享给任何人
- 如 Key 疑似泄露，请到 [DeepSeek 开放平台](https://platform.deepseek.com) 重新生成
- 本工具仅调用官方接口，不会把 Key 发送到第三方服务器

## 📄 License

[MIT](LICENSE) © linnin233
