# Gnoix-RelocPlugin

[Gnoix](https://github.com/oilycn/Gnoix) 的运行时虚拟定位插件（`.gnoixplugin`），基于 [Reloc](https://github.com/Reukix/Reloc) 的核心实现（CoreAccessories 虚拟外设 + iAP2 + MFi-v3 + NMEA）。

## 功能特性

- **多种选点方式**：地图选点 / 地点搜索 / 手动输入 WGS-84 坐标与海拔
- **坐标系纠偏**：中国大陆 GCJ-02 ↔ WGS-84 自动纠偏
- **虚拟外设定位**：基于 CoreAccessories 虚拟外设注入 NMEA 定位数据，支持后台保活与协议日志查看
- **快速恢复**：一键停止模拟并恢复真实定位

## 安装插件

1. 前往本仓库 [Releases](https://github.com/oilycn/Gnoix-RelocPlugin/releases) 下载 `RelocPlugin.gnoixplugin`；
2. 打开 Gnoix → **设置 → 插件管理 → 从文件导入插件**，选择下载的 `RelocPlugin.gnoixplugin`；
   （或直接将解压后的 `RelocPlugin.framework` 放入「文件 → 我的 iPhone → Gnoix → Plugins」）
3. 彻底关闭并重新打开 Gnoix，插件即会使用当前自签证书自动重签并加载。

> **权限提示**：如需后台持续定位，请在系统 **设置 → 隐私与安全性 → 定位服务 → Gnoix** 中将定位权限设为「始终」并开启「精确位置」。

## MFi-v3 凭据说明

虚拟外设定位需要合法的 Apple MFi-v3 凭据：

- `certificate.p7b`
- `identity.pk8`

**本仓库源码与 Release 发布的 `.gnoixplugin` 均不包含任何 MFi 凭据。** 可通过以下任一方式自行提供：

1. **App 内导入（推荐）**：在 Gnoix 的「设置 → 定位凭据」页面分别导入 `certificate.p7b` 与 `identity.pk8`（保存至插件沙盒 `Application Support/GnoixPlugins/Reloc/MFi/`）；
2. **文件目录放入**：放入宿主沙盒 `Documents/Reloc/MFi/`；
3. **自行编译打入**：将凭据放入 `Resources/MFi/` 后在 Gnoix 主工程中重新编译。

未提供凭据时，插件可以正常加载并浏览界面，但「开始定位」会提示缺少凭据。

> ⚠️ **安全与合规提醒**：不要把从第三方 IPA 中提取的 MFi 凭据随插件公开分发。这些凭据属于 Apple MFi 体系，Apple 随时可以撤销；公开发布前请确保不要将凭据打入插件包或提交至公开仓库。

## 从源码构建

本插件遵循 Gnoix 插件契约（`GnoixPluginKit`，API v1），在 Gnoix 主工程中编译打包：

1. 将本仓库内容放置于 Gnoix 主工程的 `RelocPlugin/` 目录，`RelocPlugin-Info.plist` 放置于 `PluginSupport/RelocPlugin-Info.plist`；
2. 在 Gnoix 根目录执行插件打包脚本：

```bash
./scripts/build_plugins.sh RelocPlugin
```

构建完成后将在 `dist/plugins/RelocPlugin.gnoixplugin` 生成自包含插件包。

## 目录结构

```text
.
├── RelocPlugin-Info.plist          # 插件元信息（ID、入口类、API 版本）
├── Resources/
│   └── MFi/.gitkeep                # 本地构建时可选放置 MFi 凭据（已加入 .gitignore）
└── Sources/
    ├── Core/
    │   ├── ObjC/                   # ASN.1 DER、iAP2、MFi 签名、虚拟外设传输层
    │   └── Swift/                  # 外设定位会话、NMEA 生成、轨迹/摇杆驱动、后台保活
    ├── Plugin/                     # GnoixPluginKit 接入与 MFi 凭据管理
    └── UI/                         # 地图选点与定位控制界面
```

## 致谢与许可证

- 核心协议与虚拟外设定位实现来自 [Reukix/Reloc](https://github.com/Reukix/Reloc)。
- 本项目按 **GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)** 开源，详见 [LICENSE](./LICENSE)。分发包含本插件的构建产物时，请遵守 AGPL-3.0 的源码提供义务。
