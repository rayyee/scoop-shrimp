# scoop-shrimp

A tiny Scoop bucket. Short and sharp.

## Add this bucket

```powershell
scoop bucket add shrimp https://github.com/rayyee/scoop-shrimp
```

## Available apps

| App | Description |
|-----|-------------|
| `Hermes-CN-Desktop-portable` | Hermes Agent 中文社区桌面版便携版 |
| `workbuddy-cn` | 腾讯 WorkBuddy 国内版（codebuddy.cn） |
| `workbuddy-intl` | 腾讯 WorkBuddy 国际版（workbuddy.ai） |
| `qoder-app-cn` | Qoder 桌面版国内版（qoder.cn，`Qoder CN.exe`） |

## 自动更新（GitHub Actions）

仓库带两个 workflow，都不需要任何 secret：

| 文件 | 触发 | 做什么 |
|---|---|---|
| `.github/workflows/excavator.yml` | 每 4 小时 + 手动 | 跑 Scoop 的 Excavator（等价于 `auto-pr.ps1 -Dir bucket -Push`）：对 `bucket/` 下**所有**清单执行 `checkver`，有新版就 autoupdate 出新的 `version` / `url` / `hash` 并直接提交到 `main` |
| `.github/workflows/ci.yml` | push / PR | 校验每个清单：JSON 合法性、`version` / `description` / `homepage` / `license` / `checkver` / `autoupdate` 齐全、`hash` 非空 |

要点：

- **新加清单不用改 workflow。** Excavator 扫的是整个 `bucket/` 目录，`checkver` + `autoupdate` 写对了就会被自动接管。
- **Excavator 直接推 `main`**（不建 PR），所以 CI 是唯一的刹车；清单字段缺失或 hash 为空会让 CI 红。
- 手动跑一次：仓库 Actions → **Excavator** → *Run workflow*；本地等价命令是 `scoop checkver -Dir bucket -u`（也可以 `-App <name>` 只跑一个）。
- 本地何时能看到新版：`scoop update` 会先 `git pull` 所有 bucket 再比版本，所以 Excavator 一提交，你下次 `scoop update` / `scoop status` 就能看到（`scoop update <app>` 只看已拉的清单，不会自己去问上游接口）。

## Hermes-CN-Desktop-portable

```powershell
scoop install shrimp/Hermes-CN-Desktop-portable
```

A “Hermes Agent CN Desktop” shortcut will appear in your Start Menu after installation.

Version tracking is driven by the manifest’s `checkver` and `autoupdate` blocks pointing at the upstream GitHub Releases, and bumped automatically by the bucket-wide Excavator workflow (see [自动更新](#自动更新github-actions)).

```powershell
scoop update Hermes-CN-Desktop-portable
scoop uninstall Hermes-CN-Desktop-portable
```

Uninstall removes the application directory, Start Menu shortcut, shim, and the `current` junction. The portable `data/` folder lives inside the version directory, so it is removed together with the app. No extra cleanup step is needed for the current portable packaging.

## workbuddy-cn

腾讯 WorkBuddy **国内版**，来自 `codebuddy.cn`，主程序 `WorkBuddy.exe`，
数据目录 `%APPDATA%\WorkBuddy`。

```powershell
scoop install shrimp/workbuddy-cn
```

安装后开始菜单会出现 “WorkBuddy” 快捷方式。它实际指向安装目录里的 `WorkBuddy.vbs`：5.12 起的 stub 启动器走 `current` 这条 junction 路径时只做签名校验就退出，走真实版本目录才会拉起应用，而版本目录名随版本变化，所以由 `pre_install` 每次安装时生成一个写死路径的 VBS 来转发。启动器还会显式把数据目录固定到 `%USERPROFILE%\.workbuddy`（并清掉宿主继承的 `ELECTRON_RUN_AS_NODE` / `NODE_OPTIONS`），从别的终端或国际版进程环境里启动也不会串目录。

### 安装方式

官方只提供 NSIS 安装包。清单把它当 7z 解（`#/dl.7z`），再由 `pre_install` 从 `$PLUGINSDIR\app-64.7z` 里取出真正的 Electron 应用，所以不需要管理员权限，也不会写入注册表或 Program Files。

5.12 起官方改成 `versions/<ver>` 版本化布局，根目录的 `WorkBuddy.exe` 只是 stub 启动器，必须先跑一次 `--wb-activation-initialize` 写出 `activation.record`，否则启动报 `The application cannot start safely.`。`pre_install` 在检测到 `versions\` 时补跑这一步（5.11 及更早是扁平布局，跳过）。

### 数据目录

应用会把数据写在 `%APPDATA%\WorkBuddy` 和 `%USERPROFILE%\.workbuddy`。安装时这两个目录会被换成指向 `persist\workbuddy-cn` 的 junction，于是：

- 升级、卸载重装都不会丢登录态和配置；
- 卸载只摘掉 junction，`persist` 里的数据保留，重新安装自动接回；
- 如果这两个目录本来就有数据（例如以前用官方安装包装过），首次安装会把它们搬进 `persist`；若 `persist` 里也已经有数据，只告警、不动任何一方。

彻底清理残留数据：

```powershell
scoop uninstall workbuddy-cn
Remove-Item "$env:SCOOP\persist\workbuddy-cn" -Recurse -Force
```

### 更新

```powershell
scoop update
scoop update workbuddy-cn
```

`checkver` 直接读官方更新接口 `https://www.codebuddy.cn/v2/update?platform=workbuddy-win32-x64-user`，一次拿到 `productVersion`、`url`、`sha256hash` 三个值，`autoupdate` 用它们拼 URL 并填 hash，不依赖 winget-pkgs 或任何第三方仓库。

清单的 bump 由 [Excavator](#自动更新github-actions) 每 4 小时自动完成，正常情况下你只需要 `scoop update`。两点需要注意：

1. **不会自动降级。** 官方接口在灰度发布或回滚期间可能返回比清单更低的版本（例如接口仍指向 `5.8.3.41334564`，而 CDN 上已有 `5.9.2.42136757`）。`checkver` 里做了版本比较，只有接口版本更高时才提示更新，避免 `scoop checkver -u` 把版本改小。
2. **不要对这份清单用 `scoop checkver -u -ForceUpdate`。** 强制更新时脚本会走“无需更新”分支，URL 为空。
3. hash 走 `autoupdate.hash.jsonpath` 从接口取，**不会下载 439 MiB 的安装包**，所以 CI 里跑一次只要几秒。

### 卸载

```powershell
scoop uninstall workbuddy-cn
```

只删除应用目录、快捷方式和两个数据 junction；`persist` 数据保留（见上）。

## workbuddy-intl

腾讯 WorkBuddy **国际版**，来自 `workbuddy.ai`，主程序 `WorkBuddyAI.exe`。

```powershell
scoop install shrimp/workbuddy-intl
```

安装后开始菜单会出现 “WorkBuddyAI” 快捷方式。它实际指向安装目录里的 `WorkBuddyAI.vbs`：5.12 起的 stub 启动器走 `current` 这条 junction 路径时只做签名校验就退出，走真实版本目录才会拉起应用，而版本目录名随版本变化，所以由 `pre_install` 每次安装时生成一个写死路径的 VBS 来转发（与 `workbuddy-cn` 同一套做法）。

### 安装方式

官方只提供 NSIS 安装包。清单把它当 7z 解（`#/dl.7z`），再由 `pre_install` 从 `$PLUGINSDIR\app*.7z` 里取出真正的 Electron 应用，不需要管理员权限，也不写注册表。

5.12 起包内是 `versions/<ver>` 版本化布局，根目录的 `WorkBuddyAI.exe` 只是 stub 启动器，必须先跑一次 `--wb-activation-initialize` 写出 `activation.record`，否则启动报 `The application cannot start safely.`。`pre_install` 解压后补跑这一步。

### 更新

```powershell
scoop update
scoop update workbuddy-intl
```

`checkver` 直接读官方更新接口 `https://www.workbuddy.ai/v2/update?platform=workbuddy-win32-x64-user`，一次拿到 `productVersion`、`url`、`sha256hash`，`autoupdate` 用它们拼 URL 并填 hash。接口版本高于清单版本才更新（避免灰度回滚时降级），`hash` 走接口的 `sha256hash`，不下载安装包。

### 数据目录

应用默认把数据写在 `%USERPROFILE%\.workbuddy`。本清单在启动器 `WorkBuddyAI.vbs` 里设置
`WORKBUDDY_CONFIG_DIR`、`WORKBUDDY_USER_DATA_DIR`（`.workbuddy-intl\app`）、`WORKBUDDY_DATA_FOLDER_NAME`
指向 `%USERPROFILE%\.workbuddy-intl`，与 `workbuddy-cn` 的 `.workbuddy` 完全分开，因此
**国内版和国际版可以同时运行**：各自的单实例锁、数据库、登录态、配置、插件与缓存互不干扰。
`workbuddy-cn` 的 `WorkBuddy.vbs` 也显式固定到 `.workbuddy`，两边对称，不会因为从对方的环境启动而串目录。

注意：

- 国际版使用独立数据目录，首次启动需要单独登录；
- `%APPDATA%\WorkBuddy` 下的少量启动日志仍为共用，不影响同时运行；
- 两个启动器都会移除从宿主继承的 `ELECTRON_RUN_AS_NODE` / `NODE_OPTIONS`，从 WorkBuddy 内置终端启动也不会被带偏。

### 卸载

```powershell
scoop uninstall workbuddy-intl
```

只删除应用目录和快捷方式，数据目录保留。

## qoder-app-cn

Qoder **桌面版**国内版（Agent 工作台），来自 `qoder.cn`，主程序 `Qoder CN.exe`。

`~/.qoder-cn` 是共用的 CLI 配置目录（`qoderclicn`、`qoder-cn-computer-use` 等），
本清单**不接管**它。

```powershell
scoop install shrimp/qoder-app-cn
```

安装后开始菜单会出现 “Qoder CN” 快捷方式。

### 安装方式

官方只提供 NSIS 安装包。清单把它当 7z 解（`#/dl.7z`），再由 `pre_install` 从 `$PLUGINSDIR\app-64.7z` 里取出真正的 Electron 应用，所以不需要管理员权限，也不写注册表卸载项。

`pre_install` 还会把 `resources/install-type.json` 从官方默认的 `{"installType":"user"}` 改成 `{"installType":"portable"}`。这不是随便改的：官方包以 `user` 身份运行时，应用会启动自己的 `DesktopUpdateScheduler` 往 `%LOCALAPPDATA%` 里换文件、抢着自更新，和 Scoop 的版本管理直接打架；改成 `portable` 后应用内更新关闭，日志里是 `Background Desktop update checks are disabled`，版本完全交给 Scoop。

### 数据目录

应用把登录态、会话、设置写在 `%APPDATA%\com.qodercn.app.stable`（取自包内 `resources/product.json` 的 `dataDirectoryName`）。安装时这个目录会被换成指向 `persist\qoder-app-cn` 的 junction，于是：

- 升级、卸载重装都不会丢登录态和配置；
- 卸载只摘链接，`persist` 里的数据保留。

### 更新

```powershell
scoop update
scoop update qoder-app-cn
```

`checkver` 读官方 electron-updater 的元数据 `https://static.qoder.com.cn/qoder-app/releases/latest.yml`（`version:` 字段），`autoupdate` 用 `$version` 拼出 `.../releases/$version/Qoder-CN-win-x64-user.exe`，hash 从同目录 `latest.yml` 的 `sha256:` 取——**不会下载 265 MiB 的安装包**，CI 跑一次几秒。

> `latest` 这个软链目录只放出 `latest.yml` 和 `.exe`；带版本的 `latest.yml`（`releases/<version>/latest.yml`）也存在，所以 autoupdate 按版本号取 hash 是稳的。

### 卸载

```powershell
scoop uninstall qoder-app-cn
```

彻底清理：

```powershell
scoop uninstall qoder-app-cn
Remove-Item "$env:SCOOP\persist\qoder-app-cn" -Recurse -Force
```

## 工具脚本

### `scripts/scoop-fix-longpath.ps1`

清理超长路径（>260 字符）残留目录，修复 `scoop cleanup <app>` / `Remove-Item -Recurse` 报
“未能找到路径的一部分”（DirectoryNotFoundException）。Electron 应用内嵌的深层资源
（如 `...\skills\...\template\*.mdx` 正好 260 字符）会触发。

删除走 .NET 长路径 API / robocopy，不调用 PowerShell 的 `Remove-Item`，因此也不会被宿主的
批量删除护栏（safe-delete bulk guard）拦下。`-ScoopApp` 还能收尾 `scoop uninstall` 中途失败的残留：
若 `current` 缺失或指向的版本已不存在，会删掉全部版本目录、残留的 `current` 链接以及空的 `apps\<app>` 目录。

```powershell
# 清理某个应用除 current 外的全部旧版本目录（scoop cleanup 失败后的收尾）
.\scripts\scoop-fix-longpath.ps1 -ScoopApp workbuddy

# scoop uninstall 中途失败（current 已被删、版本目录残留）时整个清干净
.\scripts\scoop-fix-longpath.ps1 -ScoopApp workbuddy-intl

# 删除单个目录，默认 Auto：\\?\ 长路径 → robocopy 空目录镜像 → cmd rd 兜底
.\scripts\scoop-fix-longpath.ps1 -Path 'D:\Applications\Scoop\apps\workbuddy\5.11.4.44121853'

# 指定方式 / 只预演
.\scripts\scoop-fix-longpath.ps1 -Path 'D:\Applications\Scoop\apps\workbuddy\5.11.4.44121853' -Method Robocopy -WhatIf
```

删除前有护栏：拒绝盘符根、层级过浅的一级目录、Scoop 根目录与 `apps` 等受保护目录；遇到 junction 只删链接不进入目标；删完做存在性校验，退出码 0 / 1。
