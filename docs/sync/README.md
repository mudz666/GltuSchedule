# 桂旅课表 · Mac 测试版

最低 macOS 14，Android 8 及以上。课程和考试在 Android 端维护。Mac 可以离线浏览最近一次同步的内容，独立修改显示和提醒。

## 首次使用

1. 从 [GitHub Releases](https://github.com/mudz666/GltuSchedule-Android/releases/latest) 下载 macOS 通用版 DMG，打开后将 GltuSchedule 拖入 Applications，再从「应用程序」启动。测试版未经 Apple 公证，系统可能阻止打开。菜单栏出现「▦ 课表」。允许系统通知和本地网络访问。登录项可在「设备同步」里管理。
2. 点击菜单栏的「扫码连接手机」，选择「生成配对码」。二维码仅限两分钟内一次使用，重新配对会取代原设备。
3. Android 端安装同一构建的调试 APK，在「设置 → 扫码配对」允许相机权限，用手机扫描 Mac 上的二维码。检查两端同步状态。若原应用签名不同，Android 会拒绝覆盖安装，请先备份课表并使用相同签名构建，避免丢失本地记录。
4. 打开 Mac 菜单栏的「完整课表」。从侧栏查看周课表、月视图、课程和考试，点卡片可覆盖单项提醒。提前分钟数可填写 `1440,60`，`-1` 关闭，清空后恢复继承。
5. 在桌面右键选择「编辑小组件」，搜索「桂旅课表」。小号显示当前或下一项，中号显示今天，大号显示整周。组件配置在「外观与菜单栏」，拖动字段可调整顺序。
6. 手机应用处于前台时保持连接，打开或修改课表会发送更新。Mac 手动刷新需要手机应用在线。断网、休眠或局域网设备隔离时保留上次数据。校园网无法发现设备时可改用允许客户端互访的家庭网络。

## 构建与验证

在仓库根目录执行以下命令。Xcode 工程已提交，无需安装生成器。

```sh
(cd app-android && sh gradlew testDebugUnitTest assembleDebug)
(cd app-macos && xcodebuild -project GltuSchedule.xcodeproj -scheme GltuSchedule -destination 'platform=macOS' -derivedDataPath build test)
```

Mac 产物在 `app-macos/build/Build/Products/Debug/`，APK 在 `app-android/app/build/outputs/apk/debug/`。使用本地临时签名时，若扩展未出现在组件库或无法共享数据，在 Xcode 为两个目标选择相同的开发团队，启用有效的 App Groups 签名，并确保两个 entitlements 与 Cache.shared 使用相同的组。分发到其他 Mac 前需要适用的签名和公证。

## 本地复现 DMG 构建

从仓库根目录执行以下命令。脚本将测试应用、构建 Intel 和 Apple 芯片通用版、验证应用与组件的版本和签名，再只读挂载 DMG 检查安装快捷方式。产物位于 `dist/`。

```bash
python3 -m venv build/dmg-tools
build/dmg-tools/bin/pip install dmgbuild==1.6.5 ds_store==1.3.1 mac_alias==2.2.2
PATH="$PWD/build/dmg-tools/bin:$PATH" VERSION=0.16.0 CODE=16 bash .github/build-macos.sh
```

## 协议 v1

- Mac 使用 Bonjour 发布 `_gltuschedule._tcp`。手机以二维码中的服务名发现端口，并以二维码内的 SHA-256 证书指纹验证本地 TLS 证书。二维码字段为 version、service、pin、code。配对码和令牌不写入日志。
- 手机建立 WSS 连接后发送 `hello`，包含随机 sourceId 和 credential。首次使用一次性配对码，收到 `ready` 后保存设备令牌。Mac 凭据保存在钥匙串，Android 使用应用私有的 noBackupFilesDir。换账号须重新配对。解除绑定时在两端分别清除配对，Mac 保留本地课表。
- 手机发送 [snapshot 样例](snapshot.json) 所示的完整 JSON。时间为 Unix 秒，日历使用手机时区。每条课程包含实际日期、节次与上课起止时间，考试结束时间允许缺失。提醒分钟数为负代表关闭。tomorrow 为从午夜起计算的分钟数。
- Mac 校验来源和递增修订号，SwiftData 写入成功后返回 ack。旧修订号被拒绝，同一版本重复传输仅回执。Mac 可发送 requestSnapshot。已取消或改期的旧通知会重排。近期通知按时间顺序最多安排 60 条，应用启动、唤醒、同步和运行期间补排。
- Mac 不接收教务凭据。组件从共享目录读取最近的显示快照。用户关闭主窗口后菜单栏继续运行，选择「退出」将停止接收同步。

## 真机验收清单

- 首次扫码、重复扫码、解除绑定、断开网络后重新连接、手机切换账号。
- 对比假期、调休补课、不规则周次和考试座位。验证考试冲突仅暂停当次课程通知，改期后旧时间不再弹出。
- 检查三个组件尺寸与午夜切换，登录后菜单栏静默启动，休眠唤醒后进度正确。系统控制组件刷新时机。
- 在系统设置拒绝再恢复通知权限，检查跨午夜免打扰、课程单独提醒与多次提醒。
