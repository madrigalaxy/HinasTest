# M321 HiNAS RTL8192EU (`0bda:818b`) Driver Builder

使用 GitHub Actions 为荣耀 MediaQ M321（Hi3798Mv100）上的 HiNAS 系统交叉编译 **RTL8192EU** 无线网卡驱动 `8192eu.ko`。

## 目标环境

- 内核：`4.4.35_ecoo_81082668 #1 SMP Tue Aug 26 13:52:00 CST 2025 armv7l`
- 编译器：`gcc-linaro-6.5.0-2018.12-x86_64_arm-linux-gnueabihf`（与原内核 GCC 6.5.0 一致）
- 目标 `vermagic`：`4.4.35_ecoo_81082668 SMP mod_unload ARMv7 p2v8 `（无 `modversions`）
- 硬件 USB ID：`0bda:818b`（Realtek RTL8192EU 802.11b/g/n WLAN Adapter）
- 内核源码：`teasiu/HiSTBLinuxKernel` (`linux-4.4.y`)
- 驱动源码：`Mange/rtl8192eu-linux-driver` (`realtek-4.4.x`)，已内置 `CONFIG_EMBEDDED_FWIMG`（无需额外固件文件）

## 使用步骤

1. 在 GitHub 创建一个新仓库（建议 Public 或 Private 均可，Actions 免费运行）。
2. 将本目录推送到该仓库：
   ```bash
   git init
   git add .
   git commit -m "Add GitHub Actions workflow for M321 HiNAS RTL8192EU"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
3. 推送后 GitHub Actions 会自动触发编译（约 2–4 分钟），完成后在 Actions 页面下载 Artifact：`rtl8192eu-4.4.35_ecoo_81082668`。
4. 将其中的 `8192eu.ko` 和 `undefined_symbols.txt` 拿回本地，先核对所有未定义符号是否都在盒子 `/proc/kallsyms` 中，再传到盒子执行：
   ```bash
   insmod 8192eu.ko
   dmesg | tail -n 30
   ip -br link
   iw dev
   ```
