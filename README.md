# fastboot-flash

适用于 Android A/B（动态分区 / `super`）设备的 Windows Fastboot 全量官方固件线刷脚本，支持自动检测镜像目录、自动跳过缺失分区并在刷入前列出完整刷机计划。

> [!WARNING]
> **高风险操作警告**：本脚本会执行 `fastboot erase metadata` 与 `fastboot -w`，**清空手机上的全部用户数据（恢复出厂设置）**。刷机前请务必完整备份个人资料，并确认固件包与当前设备型号完全匹配，错误刷写可能导致设备变砖。

## 主要特性

- **自动定位 `.img` 镜像目录**：支持拖拽文件夹到脚本上、命令行传参、自动探测当前目录/脚本目录/`images` 子目录；若均未找到则提示手动输入路径。
- **自动跳过缺失分区**：仅刷入实际存在的 `<分区名>.img`，缺少的镜像自动跳过并在计划中标注。
- **刷机前完整计划预览**：在确认刷机前清晰列出待刷入的底层固件分区、Boot/AVB 分区、`super` 或逻辑分区、跳过的分区，以及未在列表中的未知 `.img` 文件警告。
- **兼容 `super.img` 与拆分逻辑分区**：存在 `super.img` 时直接刷入；否则自动重启至 `fastbootd`，清理残留的 `*-cow`（OTA 快照）分区后再逐个刷入逻辑分区。
- **多重安全校验**：
  - 可选 `EXPECTED_PRODUCT` 机型代号校验（通过 `fastboot getvar product` 比对）。
  - Bootloader 解锁状态检查（`fastboot getvar unlocked`）。
  - 刷入前需手动输入 `YES` 二次确认。
- **平台兼容性广**：内置常见高通（Qualcomm）与联发科（MediaTek）底层固件分区名称。

## 环境准备

1. **Android 设备**：已解锁 Bootloader 的 A/B 动态分区机型，并已重启进入 Bootloader（Fastboot）模式（通常为关机状态下按住 **电源键 + 音量下键**）。
2. **驱动程序**：Windows 已正确安装对应设备的 Fastboot USB 驱动，确保连接电脑后能正常识别。
3. **Platform-Tools**：下载 Android `platform-tools`，将 `fastboot.exe` 所在目录加入系统 `PATH`，或直接将整个 `platform-tools` 文件夹放在 `flash_all.bat` 同级目录下（脚本会自动优先加载同目录下的 `platform-tools\fastboot.exe`）。

## 使用方法

- **方式 1（拖拽文件夹）**：将存放 `.img` 镜像文件的文件夹直接拖到 `flash_all.bat` 图标上松开。
- **方式 2（双击直接运行）**：双击 `flash_all.bat`，脚本将按以下顺序自动查找首个包含 `*.img` 的目录：
  1. 命令行传入的目录参数
  2. 当前工作目录（`%CD%`）
  3. 当前工作目录`\images`
  4. 脚本所在目录`\images`
  5. 脚本所在目录
  6. 若上述目录均未找到 `.img` 文件，则提示手动输入文件夹路径（留空回车可退出）
- **方式 3（命令行传参）**：
  ```bat
  flash_all.bat "D:\rom\images"
  ```

确认检测到的设备信息与刷机计划无误后，按提示输入 `YES` 并回车即可开始刷机。

## 刷机流程（4 步）

1. **`[1/4]` 切换活动槽位**：执行 `fastboot --set-active=a`，将活动槽位设为 A。
2. **`[2/4]` 刷入固件与引导分区**：使用 `fastboot --slot=all flash` 将检测到的底层固件（`FIRMWARE_PARTS`）与 Boot/AVB 镜像（`BOOT_PARTS`）刷入 A/B 双槽位。
3. **`[3/4]` 刷入系统分区**：
   - 若目录中存在 `super.img`，直接执行 `fastboot flash super`；
   - 否则自动执行 `fastboot reboot fastboot` 进入 `fastbootd`，删除残留的 `*_a-cow` 与 `*_b-cow` 分区以释放空间，逐个刷入逻辑分区（`LOGICAL_PARTS`）后再执行 `fastboot reboot bootloader` 返回 Bootloader。
4. **`[4/4]` 清除用户数据并重启**：依次执行 `fastboot erase metadata` 与 `fastboot -w`，完成后自动重启设备（首次开机耗时较长，请耐心等待）。

## 自定义配置

可用文本编辑器打开 `flash_all.bat`，修改顶部配置区：

- **开启机型防错刷校验**：将 `EXPECTED_PRODUCT` 设为目标设备的代号（即 `fastboot getvar product` 返回的值），例如：
  ```bat
  set "EXPECTED_PRODUCT=marble"
  ```
  留空则跳过该检查。
- **补充未识别的分区**：如果刷机前预览出现如下警告：
  ```text
  [WARN] Not flashed, unknown partition: <分区名>
  ```
  可根据该分区的类型，将 `<分区名>` 添加到脚本顶部的 `FIRMWARE_PARTS`（双槽固件）、`BOOT_PARTS`（双槽引导/AVB）或 `LOGICAL_PARTS`（`fastbootd` 逻辑分区）变量中（用空格分隔）。

## 已知限制与风险提示

- **路径不能包含感叹号 `!`**：脚本启用了 `EnableDelayedExpansion`，文件夹路径中含有 `!` 会导致路径解析异常。
- **仅适用 A/B 动态分区机型**：本脚本针对现代 A/B（或虚拟 A/B）动态分区设备设计，不支持早期的传统单槽位（A-only）机型。
- **中途失败切勿重启**：若刷机过程中提示 `FLASH FAILED`，**请勿直接重启手机**，先排查错误提示并解决（如更换 USB 接口/数据线、补齐依赖等）后重新运行脚本。
