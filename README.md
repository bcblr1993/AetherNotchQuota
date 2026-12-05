# AetherNotchQuota

<img src="Packaging/AppIcon-1024.png" width="112" alt="AetherNotchQuota 应用图标" />

[![CI](https://github.com/bcblr1993/AetherNotchQuota/actions/workflows/ci.yml/badge.svg)](https://github.com/bcblr1993/AetherNotchQuota/actions/workflows/ci.yml)
[![下载最新版](https://img.shields.io/github/v/release/bcblr1993/AetherNotchQuota?label=下载最新版)](https://github.com/bcblr1993/AetherNotchQuota/releases/latest)

**AI 额度，一眼就知道。**

AetherNotchQuota 是 Apple Silicon Mac 上的原生 AI 订阅额度助手。把 **Codex、Claude、Antigravity** 的剩余额度和重置时间放在刘海、菜单栏或可拖动侧边栏，按自己的习惯选择账号、调整顺序、换上可爱的小伙伴。

[官网](https://aethernative.com/apps/notchquota/) · [下载正式版](https://github.com/bcblr1993/AetherNotchQuota/releases/latest) · [使用帮助](https://aethernative.com/apps/notchquota/support/) · [更新记录](CHANGELOG.md) · [反馈问题](https://github.com/bcblr1993/AetherNotchQuota/issues/new/choose)

## 0.3.0 · 零遮挡顶部悬浮、贴边侧栏、全家桶总览与独立桌面灵宠

本版围绕 **macOS 27 零遮挡兼容** 与 **多模型效率决策** 全面重构：

- **三大效率形态 + 独立灵宠**：顶部灵动模式可在 **菜单栏下方安全悬浮**（macOS 27+ 默认）与贴合刘海间切换；侧边栏新增 **10pt 贴边微把手**（鼠标滑入即展）与 **5h/7d 双条进度**；菜单栏新增 **多工具并排显示**；**星尘灵狐 / 月影黑猫** 彻底解耦为跨模式独立桌面灵宠层。
- **全家桶总览 & 智能额度聚焦**：一屏对比所有账号与「最充裕 / 最快恢复」推荐；支持为单账号 **置顶主关注额度池**、**折叠次要池** 与 **消耗节奏提示**。
- **系统集成与迁移**：新增零轮询 **全局快捷键**（`⌥⇧Q`）、原生 **App Intents（快捷指令/Spotlight 只读查额度）** 以及零凭据 **JSON 偏好导出/导入**。详细记录见 [CHANGELOG](CHANGELOG.md)。

## 选一种适合你的显示方式

| 模式 | 日常使用 |
| --- | --- |
| **顶部灵动模式** | macOS 27+ 默认贴菜单栏下方 4pt 居中悬浮零遮挡，也可贴合刘海；15 秒无操作收起详情。 |
| **菜单栏模式** | 支持 **单槽轮换** 与 **多工具并排**，点开即看 **全家桶总览（含最充裕/最快恢复推荐）** 与单账号详情。 |
| **侧边栏模式** | 常驻显示 **5h/7d 双条进度**；开启自动收起后化为 **10pt 贴边微把手**，鼠标滑到边缘自动展开。 |

（可在偏好设置或右键菜单中随时启用 **全局快捷键 `⌥⇧Q`**，一键居中呼出「全家桶总览」。）

<table>
<tr><th>灵动岛详情</th><th>菜单栏面板</th><th>侧边栏详情</th></tr>
<tr>
<td><img src="docs/images/details.png" width="279" alt="灵动岛详情展示各周期额度和重置时间" /></td>
<td><img src="docs/images/menu-single-detail.png" width="320" alt="菜单栏单账号面板，点击头像切换" /></td>
<td><img src="docs/images/sidebar-detail.png" width="320" alt="侧边栏账号详情，可点击固定" /></td>
</tr>
</table>

## 桌面灵宠陪伴：独立开启的星尘灵狐与月影黑猫

桌面灵宠与主界面解耦，无论你选择侧边栏、菜单栏还是顶部悬浮模式，都可以随时开启 **星尘灵狐（Aether Kitsune）** 与 **月影黑猫（Astral Velvet Kitty）**：

- **能走会动的三档漫游**：支持 **边缘漫游**（底边散步、爬墙偷看、卷尾打盹）、**跟随光标** 与 **原地停留**，多显示器下始终留在你放置的那块屏幕，且旧版偏好设置自动迁移无损兼容。
- **丰富手感互动**：移动悬停轻嗅与逗扑、**单击戳戳**（连戳 4 次冲刺逃跑做鬼脸）、**长按揉肚皮**（三段递进打呼噜与爱心气泡）、**拖拽拎起甩腿与轻抛反弹**、**`⌥ 点击` 或右键抛扔星光能量球 / 星星饼干**，**双击灵宠** 就地展开智能额度条。
- **轻量零卡顿与 0 Hz 静止节能**：HEIC 图集后台异步解码，不阻塞主线程与其它应用；始终仅保持单图集驻留（约 3.38 MiB GPU 内存），隐藏或休眠即时释放；静止时彻底销毁 30 Hz 帧定时器，实测静止平均 CPU 低至 `0.015%`、空闲唤醒 `0/s`；减少动态效果与低电量模式下自动静止，可随时关闭自动日常或活泼互动。

![活体灵宠互动预览](docs/images/companion-living-spirits.gif)

保留思考泡泡（点击可直达对应账号详情）与额度恢复庆祝：思考提醒前刷新，失败、旧数据或未知额度跳过；交互和隐藏时不弹出。

## 设置与额度提醒

右键 → **偏好设置…** 集中管理外观与伙伴、账号、提醒和更新。原有右键快捷操作保留。

系统额度通知默认关闭，手动开启后才请求 macOS 权限。支持选择 20% 或 10% 阈值、恢复至 100% 通知、按账号静音和安静时段（默认 22:00–08:00）。首次读取、未知值、重复数据和长时间中断后的首次恢复不通知；只在成功刷新时判断，同一周期去重，不额外请求服务。安静时段事件不补发。

更新与诊断页可先预览再复制脱敏摘要；不自动上传，不含名称、凭据、文件路径或原始接口响应。

## 多账号，自己决定怎么显示

支持 Antigravity 多实例，使用头像、账号身份和自定义别名区分。勾选需要显示的账号，拖动调整顺序；额外实例默认不启用，普通运行中未勾选的账号不查询额度。无法自动识别的受支持实例，可手动指定应用及登录文件。

只有一个账号时固定显示；灵动岛和菜单栏可按每分钟自动轮换，侧边栏固定排列已选账号。位置、显示器、外观和账号顺序会保存在本机。

还可以临时隐藏 **15 分钟、1 小时、3 小时或 5 小时**，需要时通过菜单栏的恢复入口立即显示。

## 三步开始使用

1. 在需要查询的 Codex、Claude 或 Antigravity 中登录订阅账号，并保持网络可用。
2. 下载正式版 DMG，将 **AetherNotchQuota** 拖入“应用程序”后启动；系统询问读取登录钥匙串时，按需允许。
3. 右键打开菜单，在“显示的应用”中勾选账号，在“设置与更新”中选择显示模式、卡通外观和开机启动。

支持简体中文、English 和日本語；右键 → 设置与更新 → 语言可跟随系统或手动切换。

支持 **Apple Silicon（M 系列）· macOS 13+**。原应用关闭后仍可使用有效登录查询额度，无需额外安装 Homebrew、Python 或 Node。

正式版经过 Developer ID 签名和 Apple 公证，使用 Sparkle 在应用内检查、下载、校验和安装更新。默认每天检查一次；检查更新不会自动下载或安装。

**旧版迁移**：NotchQuota 0.1.17 及更早版本需要手动安装新版；0.1.18 及以上版本可在应用内更新。账号与偏好沿用原有设置。

## 刷新与数据说明

- 正常运行每 **3 分钟**刷新已勾选账号；同一账号的常规请求至少间隔 30 秒，休眠时暂停新请求。
- 每分钟自动轮换读取缓存，悬停查看和固定详情也不会额外查询。
- 紧凑视图显示已知窗口中最少的剩余比例，展开后分别展示各周期、模型和服务返回的重置时间。
- **绿色 >50% · 黄色 20–50% · 红色 <20%**；未知额度用灰色表示。查询失败时保留并标注旧数据，不把失败当成 0% 或 100%。
- 各服务提供的周期和重置时间可能不同；未提供的字段会明确标注，不自行推算。

## 本机处理，清楚说明边界

应用没有额度服务器，不收集使用遥测，也不向开发者上传账号或额度。认证信息仅为查询额度，通过 HTTPS 发往对应服务；本地偏好保存账号选择、别名、显示设置及必要的身份核对信息。更新检查与头像下载等会产生普通网络请求，详见 [隐私说明](PRIVACY.md)。

目前适配订阅额度，不支持第三方 API 中转站余额。登录失效、网页验证、网络故障或上游接口变化可能导致暂时无法读取，请在原应用重新登录或通过 [问题模板](https://github.com/bcblr1993/AetherNotchQuota/issues/new/choose) 反馈。不要提交凭据、Cookie 或完整认证文件。

AetherNotchQuota 是独立开发的非官方工具，与 OpenAI、Anthropic、Google 无关联。第三方名称、标识和商标归各自权利人所有。

## 更多说明与开发

[完整使用与高级说明](docs/USAGE.md) · [架构](docs/ARCHITECTURE.md) · [发布维护](docs/RELEASING.md) · [性能验证](docs/PERFORMANCE.md)

原生 Swift / AppKit，除 Sparkle 更新组件外无第三方运行时依赖。源码以 Swift Package 管理，需要 macOS、Xcode 15+ / Swift 5.9+。

```sh
git clone https://github.com/bcblr1993/AetherNotchQuota.git
cd AetherNotchQuota
swift test
./scripts/build-app.sh
open build/AetherNotchQuota.app
```

本地开发构建不等同于已公证的正式版。项目原创代码采用 [MIT](LICENSE) 许可证；第三方素材见 [声明](THIRD_PARTY_NOTICES.md)。欢迎提交 Issue / PR。

图片为本次发布对应的原生界面渲染，额度、账号名称和时间均为演示数据。
