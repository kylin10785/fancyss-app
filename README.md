# FancySS

iOS App（SwiftUI，iOS 17+），控制路由器上的 fancyss 插件：看运行状态/延迟、切节点、开关插件。

## 原理

App 通过局域网 HTTP 调路由器上的接口层（默认 `http://192.168.50.1:8899`，Bearer token 鉴权）：

| 接口 | 说明 |
|---|---|
| `GET /api/status` | 运行状态、当前节点、模式、国内外延迟 |
| `GET /api/nodes` | 节点列表（名称、延迟、是否当前） |
| `POST /api/switch` `{id}` | 切换节点 |
| `POST /api/toggle` `{enable}` | 开/关插件 |
| `POST /api/ping` `{id}` | 单节点测速 |
| `POST /api/pingall` | 全部测速 |
| `GET /api/shunt` | 分流全量：规则/兜底/流量与内存摘要/设备分流组/剩余主机 gate/预设（旧版只有规则+兜底也能解） |
| `POST /api/shunt/rule/add` | 新增分流规则（预设或自定义域名/IP） |
| `POST /api/shunt/rule/update` | 修改分流规则 |
| `POST /api/shunt/rule/delete` `{rule_id}` | 删除分流规则 |
| `POST /api/shunt/rule/copy` `{rule_id}` | 复制分流规则 |
| `POST /api/shunt/rule/reorder` `{scope, rule_ids}` | 规则排序 |
| `POST /api/shunt/target` `{rule_id, node_id}` | 改规则目标（直连 `node_id="direct"`） |
| `POST /api/shunt/toggle` `{rule_id, enabled}` | 启用/停用规则 |
| `POST /api/shunt/fallback` `{node_id}` | 改兜底节点 |
| `GET /api/dns` | 国内/可信 DNS + 模式（只读展示） |
| `GET /api/log?lines=200` | 插件日志 |
| `POST /api/restart` | 重启插件 |
| `POST /api/subscribe` | 更新订阅 |
| `GET /api/traffic` | 上/下行流量（可为 null） |
| `GET /api/health` | 连通性测试 |

路由器地址和 token 在 App 设置页里改，token 存本机钥匙串。首次打开会弹本地网络权限，要允许。

## 编译（GitHub Actions 云端出未签名 IPA）

本机没 Xcode 也没关系，工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 的 `project.yml` 生成，CI 里自动装。

1. 在 GitHub 新建一个仓库（私有即可，比如 `fancyss-app`）。
2. 把本目录推上去：

   ```bash
   cd fancyss-app
   git init
   git add .
   git commit -m "FancySS iOS app"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/fancyss-app.git
   git push -u origin main
   ```

3. 推送后 Actions 自动跑 `Build unsigned IPA`（也可以在仓库 Actions 页手动点 Run workflow）。
4. 跑完后在该次运行页面底部下载 artifact `FancySS-unsigned`，解压得到 `FancySS-unsigned.ipa`。

## 签名安装

IPA 是未签名的，用你平时的方法签名安装即可（AltStore / SideStore / 证书签名工具等，和 Pulse 那个包一样）。
Bundle ID 是 `xyz.130820.fancyss`，签名工具如果改 Bundle ID 也不影响功能（钥匙串 service 名写死，改 ID 后 token 可能读不到，重新填一次就行）。

注意：免费 Apple ID 签名 7 天过期要重签；App 只连局域网，在外面用需要先连回家里（VPN/组网），或在设置里把地址改成能通的内网地址。

## 目录

```
project.yml                     XcodeGen 工程定义（生成 FancySS.xcodeproj）
FancySS/
  FancySSApp.swift              入口
  ContentView.swift             底部 TabView：首页/节点/分流/日志/设置
  HomeView.swift                首页：状态卡/流量/重启/更新订阅
  NodesView.swift               节点页：列表/切换/单测/全测
  ShuntView.swift               分流页：状态条/设备组/剩余主机规则（增删改复制排序）/兜底 + DNS 只读
  RuleEditorView.swift          规则新建/编辑页
  Glass.swift                   液态玻璃（iOS 26 glassEffect，旧系统深色卡片回退）
  LogView.swift                 日志页：等宽字体滚动
  AppViewModel.swift            全局状态与操作
  Theme.swift                   深色 + 天选青绿主题
  SettingsView.swift            设置页：地址/token/测试连接
  SettingsStore.swift           设置存储（地址 UserDefaults，token 钥匙串）
  APIClient.swift               接口客户端
  Models.swift                  接口数据模型
  Assets.xcassets/              图标（占位，无图；想换图标往 AppIcon 里塞 1024 图）
.github/workflows/build.yml     CI：macos-26（Xcode 26）xcodegen + xcodebuild 未签名打包 IPA
```

## 本地编译（有 Mac 时）

```bash
brew install xcodegen
xcodegen generate
open FancySS.xcodeproj
```
