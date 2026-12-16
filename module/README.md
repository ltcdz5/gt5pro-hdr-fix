# 技术说明

## LUT 检测与切换

`sidecar56` 拦截 ARM64 Qualcomm SDE 的 `reg_dmav2_setup_dspp_3d_gamutv43`。仅对非空、大小为 39536 字节且模式为 17³ 的输入计算 FNV-1a。已知 SDR 指纹 `8777be4f` 优先放行。默认横屏表的原厂指纹为 `b9b4c7e9`，两个已知竖屏指纹为 `1333d2b9`、`5f8c2761`。未命中时，保留旧版 `B/R < 0.97` 的兼容规则，有竖屏校正表时采用该表。白点阈值是启发式规则。

启动脚本按已知内核基版本选择 `sidecar56.ko` 或 `sidecar56-opt184.ko`，允许基版本后带 `-*` 本地构建后缀，例如当前真机的 `-gf2a142d8d978-dirty`。不匹配的相近版本不会被放宽加载。模块选择、`insmod` 原始错误、模块未注册、LUT 大小、写入、校验和与启停失败均写入 `/data/adb/hdrfix/boot.log`。

命中时，在驱动调用期间换用一份独立快照，函数返回时恢复配置指针，驱动缓存的原表内容保持原状。下一次驱动提交时按当前预设处理。当前已编程的硬件表会维持到下一次提交，通常可通过退出并重进视频触发。半屏和画中画的覆盖取决于当次提交的表。`missed` 是 return probe 实例不足时的计数，可用于识别并发上限；此种情况下透传原表。

```sh
su -c 'cat /proc/sdehdrstat'
su -c 'cat /proc/sdehdrlut_land'
```

`calls` 仅统计已启用且已收到校正表的有效 17³ 调用。`land`、`port` 记录进入替换分支的次数，不代表硬件已成功上屏。`other` 指未替换调用，`fp` 为最后一个被检查的指纹。写 `/proc/sdehdrlut_*` 时，完整供给 39536 字节且校验通过才提交新表。片段写入和文件关闭前的未完成数据不会改动旧表。

## 表的编码

```
struct drm_msm_3d_gamut {
    u64 flags;
    u32 mode;                  // 必须为 1（mode 17）
    u32 scale_off[3][16];
    struct drm_msm_3d_col col[4][1229];   // 偏移 204，共 39328 字节
};

struct drm_msm_3d_col {
    u32 c2_c1;   // 高 16 位 = G，低 16 位 = B
    u32 c0;      // R
};
```

**通道映射：c0 = R，c1 = B，c2 = G。**

注意 **c1 是蓝，不是绿**——这一点搞错会让所有调色都往绿色跑，
是本项目踩过最大的第二个坑。确定方法：给三个通道不同的增益，拍屏幕比对。

网格索引：

```
n = g*289 + b*17 + r      // r 变化最快
entry = n / 4             // 项内偏移
table = n % 4             // 表偏移
地址 = COL_OFF + (n/4)*8 + (n%4)*1229*8
```

## WebUI 与原厂预设

保留三档预设及原有作者校准 LUT。WebUI 滑块按暗部、中调和高光计算横屏 LUT，不改竖屏校准数据。作者预设使用随包的定制 LUT，滑块是重新调参的起点。高光段补蓝受量化上限约束，算法可能降低 R/G。WebUI 的亮度预览是基于 LUT 编码值的估算，不是面板实测亮度。

「恢复原厂」关闭两个方向的 LUT 替换。开机脚本读取预设和持久关停标记。`hdr_lut.sh on` 解除手动关停，`off` 停止并尝试卸载钩子。关停 LUT 不修改亮度配置。

## ColorOS 亮度激发

在系统读取配置前，从当前固件或设备原有 `/data/system` 覆盖出发，仅编辑 `<hdr_enhance_method>` 中的应用名单与 `factor`。模块识别自己旧版安装的覆盖，保留第三方配置并在卸载时恢复。ColorOS 使用 SurfaceFlinger 的 HDR 返回值和应用名单等条件，横竖屏或应用支持度可随系统版本变化。GT5 Pro 的 ColorOS 17（`RMX3888_17.0.0.120(CN01)`）要求电量高于 20% 且省电模式关闭，已在 24% 电量下确认原厂播放器横屏 HDR 视频触发亮度激发。旧版文档在指定测试场景测得 `factor=19` 时面板亮度从 17.97 nit 升至 341.35 nit。实际功耗和相机兼容性待验证。

## 开销与验证

原版在本机 SDR 采样窗口中约有 1.26 到 4.89 次有效调用每秒，完整 FNV 逻辑对应约 49 到 189 KiB/s 的输入量。v2.4 在关闭或未载入 LUT 时跳过检测。启用时，连续提交的表经全量字节比较一致即可复用指纹。内容变化时重新计算完整 FNV，并尝试更新缓存。多路并发遇到缓存锁争用时直接计算 FNV。`cache` 记录复用次数，`fallback` 记录白点兜底成功换表次数。缓存额外占 39536 字节，分配失败时沿用完整 FNV 路径。频繁变化的表会增加比较和复制成本。

Ryzen 7 9700X 上的 WSL 用户态微基准每组重复 7 次，每次 20000 次调用。完整 FNV 的中位数为 30.88 µs，重复提交同一张表时为 0.33 µs，两张仅末字节不同的表交替提交时为 31.65 µs。测量覆盖比较、哈希和缓存复制，真机钩子耗时及电池功耗待测。

手工 v2.1 的调试常驻脚本每约 3 秒执行 SurfaceFlinger 查询，每约 30 秒执行 `dumpsys activity` 和三次 `settings`。本机抽测后按原轮询间隔折算，固定命令群约消耗单核的 6%，另有亮度变化采样和系统服务处理成本。v2.4 继续默认关闭诊断，开启时保留原采样频率，合并应用和亮度字段的文本解析，仅在写日志时取时间。面板亮度激发的电量与温升取决于内容和设备状态。

```sh
python3 -m unittest discover -s tests -v
cc -std=c11 -Wall -Wextra -Werror tests/lut_match.c -o /tmp/hdrfix-lut-test
/tmp/hdrfix-lut-test module/base_land.bin module/ghdr_lut.bin module/ghdr_port.bin
node tests/webui.mjs
```

构建 `.ko` 使用目标内核已准备的 build 目录和 `Module.symvers`，调用 `make -C <kernel-out> M=<absolute-repo>/src ARCH=arm64 LLVM=1 modules`。Release ZIP 以 `module/` 为根，`module.prop` 中的 `updateJson` 继续指向稳定远程更新源。
