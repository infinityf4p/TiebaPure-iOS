# TiebaPure-iOS

[![iOS CI](https://github.com/infinityf4p/TiebaPure-iOS/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/infinityf4p/TiebaPure-iOS/actions/workflows/ci.yml?query=branch%3Amain)
[![License](https://img.shields.io/badge/license-GPL--3.0--only-blue)](LICENSE)
[![Release](https://img.shields.io/github/v/release/infinityf4p/TiebaPure-iOS)](https://github.com/infinityf4p/TiebaPure-iOS/releases/latest)

基于 SwiftUI 的第三方百度贴吧客户端，支持 iOS 16.4 及更高版本。

## 截图

<p align="center">
  <img src="docs/images/home-light.png" width="31%" alt="未登录访客首页" />
  <img src="docs/images/thread-guest-light.png" width="31%" alt="未登录访客帖子详情" />
  <img src="docs/images/search-light.png" width="31%" alt="未登录访客搜索结果" />
</p>

<p align="center"><sub>未登录访客模式下的公开内容</sub></p>

## 功能

**浏览**（无需登录）

- 首页分为「推荐」和「热点」，左右滑动可以切换。热点支持分区和话题详情
- 进吧、吧内列表，支持「最新 / 精华」分类和按回复时间、发帖时间排序
- 点击首页左上角的刷新按钮，或在首页列表再点一次「首页」，即可回到顶部并刷新
- 搜索主题与回复，吧内搜索
- 帖子详情、楼中楼、图片缩放与保存
- 全屏视频使用系统播放器，可拖动进度、调整倍速、前后跳转 10 秒或下滑退出。加载和失败时也可直接关闭
- 正文中的贴吧帖子和吧页链接可在客户端内打开，其他可访问的 HTTPS 网页使用内置浏览器
- 点击「查看全部回复」进入楼中楼。接口提供图片时，可点开查看大图

**登录方式**

在「我的 → 登录百度账号」里，默认打开百度的账号登录页，可按页面提示使用密码或短信验证码等方式。选择「扫码登录」后，用另一台设备上的百度 App 扫码并确认。二维码由[百度登录页](https://passport.baidu.com/v2/?login)提供。过期时可点「刷新二维码」，横屏空间不足时使用右侧刷新图标。如果百度未提供扫码入口或验证未完成，可以切回「账号登录」。

**登录后**

- 消息：回复我的、@我的
- 关注或取消关注用户、贴吧，查看关注与粉丝列表
- 关注的贴吧在「进吧」里直接显示吧内等级和今日是否已签到
- 收藏帖子，收藏保存在贴吧账号里，与官方客户端同步；收藏列表支持搜索、按阅读进度筛选和批量取消
- 贴吧签到：一键为关注的贴吧签到，也可以设置每天第一次打开时自动签到
- 主帖、楼层、楼中楼点赞
- 发布文字主题，回复帖子、楼层与楼中楼；回复支持最多 9 张图片，编辑器支持贴吧表情和本机草稿
- 编辑本人资料（昵称、简介和性别）

新安装时，发帖和点赞开关默认开启，回帖默认关闭。可以在「我的 → 设置」分别调整这三项，也可以在帖子主楼或「更多」里点「开启回帖」并确认。发布、回复和资料编辑使用非官方实验接口，可能导致内容被隐藏、删除或账号受限。

如果草稿暂时读不出来，可以先重试。选择临时编辑后，本次内容不会自动保存，已有草稿也不会被替换。

**本机功能**

- 关键词 / 用户 / 贴吧屏蔽
- 「我的 → 设置 → 阅读设置」可选「看图时自动加载原图」。列表仍用预览图，打开大图后加载当前原图，会增加流量消耗
- 「我的 → 设置 → 诊断」默认关闭。开启后仅在内存里记录诊断摘要，可查看、清空或手动分享。关闭记录即清空
- 浏览历史支持搜索、筛选和批量管理，上限 500 条；阅读位置自动恢复，上限 500 条
- 可将帖子保存在本机，支持离线阅读、检查更新、导入和导出备份
- iPad 双栏布局，外观可跟随系统或手动选择浅色 / 深色，支持「减弱动态效果」
- 深链接 `tiebapure://thread/...`、`tiebapure://forum/...`，以及 Safari 分享菜单中的「用 TiebaPure 打开」

## 下载

[Releases](https://github.com/infinityf4p/TiebaPure-iOS/releases/latest) 提供已发布版本的 **未签名** IPA，安装前需要使用自己的证书重新签名。

### SideStore

[应用源文件](source.json) 跟踪已发布的稳定版 IPA。可将 [源地址](https://raw.githubusercontent.com/infinityf4p/TiebaPure-iOS/main/source.json) 复制到 SideStore 的应用源管理页，订阅版本更新。

发布新的稳定版后，维护者可用 `python3 scripts/update-sidestore-source.py <对应的未签名 IPA 路径>` 更新源文件。脚本通过 `gh` 校对发布版本、下载地址、体积和 SHA-256，并从 IPA 提取最低系统版本和隐私声明。添加 `--check` 仅检查。格式参考 [SideStore 应用源](https://docs.sidestore.io/zh/docs/advanced/app-sources) 和 [AltStore 源格式](https://faq.altstore.io/developers/make-a-source)。

## 构建

使用 Xcode 26.6 和 XcodeGen 2.45.x 构建，部署目标为 iOS 16.4。本轮在 iOS 18.3.1、18.6 和 26.5 模拟器验证。各系统覆盖的项目和旧版实机限制见 [1.5.0 版本说明](docs/release-1.5.0.md)。

```bash
xcodegen generate --spec project.yml
```

```bash
xcodebuild -project TiebaPure.xcodeproj -scheme TiebaPure \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' build
```

## 开源许可

TiebaPure-iOS 以 [GPL-3.0-only](LICENSE) 发布，不提供任何担保。项目使用的 [SwiftProtobuf](https://github.com/apple/swift-protobuf) 采用 [Apache-2.0 许可证及 Runtime Library Exception](LICENSES/SwiftProtobuf-Apache-2.0.txt)。

## 声明

本项目与百度公司、百度贴吧官方无隶属、授权或认可关系。

“百度”“贴吧”及相关名称与标识归其各自权利人所有。

## 感谢

感谢 [TiebaLite](https://github.com/HuanCheng65/TiebaLite) 为项目早期开发提供参考，也感谢 [aiotieba](https://github.com/lumina37/aiotieba) 对贴吧协议的整理与开源实现。

感谢[LINUX DO](https://linux.do/) 社区的支持。
