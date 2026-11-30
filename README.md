# AppVerFix · 应用版本修改

给**任意已安装 App** 修改版本号的工具。巨魔（TrollStore）安装，无需越狱。

> 这是独立项目，与 `wvfix`（微版助手，专改微信）互不影响。

## 能力

- 列出设备上所有 App（图标 / 名称 / Bundle ID / 当前版本）
- 选中任意 App 后自动探测：
  - `Info.plist` 里所有含 `version` 的字段
  - 二进制里所有 `x.y.z` 形式的版本字符串
- 逐字段修改，自动备份，可一键还原

## 适用场景

- 某 App 登录时提示「版本过低」
- 某 App 要求升级才能用，但不想升级
- 测试需要伪造版本号

## 支持的改法

| 类型 | 说明 | 成功率 |
|---|---|---|
| A. 读 Info.plist | 版本在 plist 里，改了就行 | 高 |
| B. 二进制硬编码 | 版本编译进程序里，需等长替换 | 中（需长度一致） |
| C. 协议版本号 | 请求头里的整数，需抓包定位 | 低（要具体分析） |

本工具覆盖 **A 和 B**。C 类需要针对具体 App 单独分析。

## 使用

1. 巨魔安装 `AppVerFix.ipa`
2. 打开 → 列表里找目标 App
3. 点进去 → 自动备份
4. 点要改的字段 → 输入新版本号
5. 点「应用改动」
6. 重建图标缓存（或重启目标 App）

## 注意事项

- **改完必须让目标进程重启**，否则它内存里还是旧版本
- 二进制替换**必须等长**（`8.0.65` → `8.0.99`，不能 `8.1`）
- 系统 App 改动风险高，建议只改用户安装的 App
- 每次进入详情页会自动备份，可在 `备份` 里还原

## 构建

推送到 GitHub 自动构建，产物在 Actions 里。

本地构建：

```sh
brew install xcodegen ldid
xcodegen generate
xcodebuild -project AppVerFix.xcodeproj -scheme AppVerFix -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

## 已知限制

- iOS 11/12 不支持（用 Swift 之外的方案另说）
- 加了壳（加密）的 App 二进制替换可能失效
- 部分 App 有反篡改检测，改完可能启动失败

## 许可证

仅供个人学习研究使用。