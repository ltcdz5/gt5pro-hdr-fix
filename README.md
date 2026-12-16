# GT5 Pro HDR Fix

一个试图修复 **realme GT5 Pro（RMX3888）播放 HDR 视频偏黄** 的 KernelSU 模块。

> 这台机器屏幕素质很好，但 HDR 视频播放时画面明显发黄，和同机器的 SDR 内容比像是换了一块屏。
>
> 排查下来问题不在 HAL，也不在播放器——**是进入 HDR 模式那一刻，驱动往 DSPP 的
> 3D gamut 表里写了一张偏暖的表，之后整个会话不再更新**。
> 本模块在那一次写入时把它换成校正过的表，其余场景一概不碰。

---

## v2.5-test

- **内核兼容**修复完整内核版本字符串匹配导致的误判。当前 6.1.157 真机的 `-gf2a142d8d978-dirty` 本地后缀可直接选择随包 `sidecar56.ko`。
- **故障日志**补齐内核选择、模块加载、LUT 写入与校验、启停失败等分支，加载失败不再静默。
- 保留 HDR 亮度激发、横竖屏 LUT、WebUI 调色、稳定渠道在线更新与手动停用逻辑。

## v2.4

- **HDR 色彩校正**通过 KernelSU 加载 `sidecar56`。已知 SDR 表直接放行，已知横竖屏 HDR 表各用自己的校正 LUT。保留白点兜底，用于兼容部分竖屏、半屏和画中画 HDR 表。
- **HDR 亮度激发**在设备 XML 的 HDR 段调整播放器名单与 `factor=19.0`。实际触发由 ColorOS 决定。确认的条件和测试范围见[技术说明](module/README.md)。
- **WebUI**支持横屏暗部、中调和高光分区调色，并保留我的预设、作者校准、原厂三种选择。校正或恢复在驱动下次提交 LUT 时生效。
- **调试日志**可从 WebUI 启停，首次安装默认关闭。用户显式开启后会记住该设置。

## 安装和更新

从[稳定版发布页](https://github.com/ltcdz5/gt5pro-hdr-fix/releases/tag/v2.4)下载 ZIP，在 KernelSU 管理器中安装并重启。设备型号为 realme GT5 Pro（RMX3888）。ZIP 内包含两个构建，启动脚本按 ABI 选取对应的 `.ko`。

| 内核 | 验证范围 |
|---|---|
| `6.1.157-android14-11-o-gdb34703cc893` | ColorOS 17 真机验证 WebUI 状态、横竖屏 LUT 命中和亮度激发。ARM64 QEMU 覆盖加载、换表、关闭和卸载 |
| `6.1.141-android14-11-o-ltcdz5-v1.1-opt184` | 交叉编译和符号版本校验 |

已安装模块可在 KernelSU 管理器中检查在线更新，统一入口仍为 `main/update.json`。本次在线更新指向 `v2.5-test`，KernelSU 中会明确显示测试版标识；后续稳定版继续通过同一入口发布。

## 管理

```sh
su -c 'cat /proc/sdehdrstat'
su -c 'sh /data/adb/modules/hdrfix/hdr_lut.sh status'
su -c 'sh /data/adb/modules/hdrfix/hdr_lut.sh off'
su -c 'sh /data/adb/modules/hdrfix/hdr_lut.sh on'
```

`off` 会记住停用 LUT 的选择。WebUI「恢复原厂」停用横竖屏 LUT 校正，选择「作者校准」可恢复。亮度增强独立运行，由卸载钩子还原模块接管的显示 XML。若仅在 KernelSU 禁用整个模块，已经应用到 `/data/system` 的亮度覆盖可能残留，完整回退请从管理器卸载并重启。

源码与审计依据见[技术说明](module/README.md)。

## 许可

项目 GPL-3.0，内核模块源码使用其 SPDX 声明的 GPL-2.0-only。
