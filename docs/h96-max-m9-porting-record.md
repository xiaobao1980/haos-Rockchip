# H96 Max M9（RK3576）双内核版移植编译记录

> 目标：把 H96 Max M9 电视盒（Rockchip RK3576，8GB RAM / 116GiB eMMC）适配进
> Home Assistant OS，主线与厂商双内核并行，云端构建、合并发布、上板验证全闭环。
> 记录时间跨度：2026-12-24 ～ 2026-12-31。
> 本文件为本地资料（含内网拓扑），不随 fork 分支推送；口令一律不落档。

---

## 1. 最终交付形态

| 项 | 值 |
|---|---|
| 仓库 | `xiaobao1980/haos-Rockchip`（fork 自 home-assistant/operating-system） |
| 分支 A | `dev` —— 主线内核 **6.18.70**，`IMAGE_SUFFIX=mainline` |
| 分支 B | `vendor_6.1.172` —— 厂商内核 **6.1.172**（armbian/linux-rockchip `6e485b9e` 提交 tarball），`IMAGE_SUFFIX=vendor` |
| OS 版本 | HAOS 19.1.dev（Buildroot 2025.02.21，Supervisor 2026.12.x） |
| Release | `h96-19.1-20261230`「Home Assistant OS 19.1 —— H96 Max M9 双内核版」，四件资产：mainline img.xz 330,367,660 B + raucb 186,191,539 B；vendor img.xz 271,780,584 B + raucb 126,910,130 B |
| 板子 | <板子IP>（hassio 用户 SSH）；构建机 <构建机IP>（免密） |
| 实测能力 | 双内核正常引导；有线/无线（2.4G+5G）；蓝牙 A2DP；HDMI；rkmpp 硬件解码；RKNPU NPU；Frigate 0.17.1-rk 检测闭环 |

## 2. 硬件档案（实测确认，非厂商标称）

- **SoC**：RK3576 八核（4×A72+4×A53），Mali G52 MP3（panfrost 可用）。
- **存储**：116 GiB eMMC（sdhci，`supports-cqe` 必须删，见 §5）。
- **有线网卡**：**RTL8211F**（PHY 地址 `reg=<0x1>`，rgmii-rxid；厂商标称与 vendor dts 注释曾误导为 YT8531，实测 RTL8211F）。
- **无线**：**AIC8800D80 SDIO**（枚举 Vendor:Device `0xc8a1:0x0082` / `0xc8a1:0x0182`，艾科半导体；vendor DTS 标注 `ap6275p` 博通系是**错的**），BT 走 uart4（ttyS4）。
- **调试串口**：**uart0（0x2ad40000）@1500000**——判据：U-Boot banner `serial@2ad40000` + 1500000 能看全 DDR/SPL/U-Boot 链路。macOS 自带串口驱动对 1.5M 波特率支持差，抓日志建议用 Linux 侧。
- **复位键**：SARADC 通道 1，按下 raw≈41~42（≈18mV，回路有串联电阻，**不是 0V**），松开 raw≈4088。
- **NPU**：RKNPU 0.9.8，vendor 内核走 `CONFIG_ROCKCHIP_RKNPU_DRM_GEM`（无 `/dev/rknpu`，librknnrt 经 `/dev/dri/renderD129`）。

## 3. 板级目录结构（两分支共同骨架）

```
buildroot-external/board/h96/h96-max-m9/
├── meta                      # BOARD_ID/IMAGE_SUFFIX/BOOT_SPL=true 等，name.sh 靠它命名产物
├── h96 专用 haos-hook.sh     # dtb/boot 文件装配（BINARIES_DIR 通配拷贝）
├── kernel.config             # 板级 kconfig 片段（只增不减，删项须写 "# CONFIG_X is not set"）
├── uboot.config / uboot-boot.ush / boot-env.txt / cmdline.txt
├── image-spl-spl.cfg / partition-spl-spl.cfg   # SPL 混合分区表
├── dts/rockchip/rk3576-h96-m9s.dts             # 主线内核用（dev 分支）
├── dts-vendor/rockchip/rk3576-h96-m9s.dts      # vendor 内核用（vendor 分支）
├── patches/uboot/0001-…adc-keys…、0002-…boot_mode…  # 下载模式键修复链
├── CONFIG/（首启预置：timesyncd.conf、network/haos-eth.nmconnection）
└── rootfs-overlay/etc/docker/daemon.json       # 全局 Docker 镜像中转
configs/h96_max_m9_defconfig                    # 两分支内核/压缩/DTS 目录不同，见 §6/§7
```

## 4. 构建环境要点（本地 haos-builder 阶段实证）

1. `make` 只能在 Linux 容器内跑，且须 `--privileged`（数据分区要 loop 设备）；仓库 Makefile 不再自带 docker 封装。
2. defconfig 写死 `BR2_DL_DIR=/cache/dl`、`BR2_CCACHE_DIR=/cache/cc`；复用缓存目录可省大部分源码下载。
3. 容器 DNS 依赖宿主 resolv.conf；宿主指 systemd-resolved stub（127.0.0.53）时容器解析必失败。
4. 弱网两件事提前做：源码包宿主 curl 带重试预取进 `/cache/dl/<包名>/`；Go 依赖 `BR2_GOPROXY="https://goproxy.cn,direct"` 并把 GOMODCACHE/GOCACHE 指到 `/cache` 持久卷。
5. **dind 陷阱**（dev 分支已删旧 dind package）：`create-data-partition.sh` 现场 `docker run docker:<ver>-dind` 联网拉镜像，拉不动时负载≈0、日志刷 `Retrying` 可白等 2 小时。解法：宿主 `docker pull` + `docker save` 进 `/cache/dl/dind/`，再 load 进构建容器 entry.sh 起的内层 dockerd。
6. HAOS 未开 `BR2_DOWNLOAD_FORCE_CHECK_HASHES`，hash 缺失/过期只告警（实测 ha-cli.hash 与 GitHub tag tarball 不一致仍照建）。
7. 构建机宿主直跑（绕容器）的三处遗留雷：output/ 下约 6 万 root 文件（`chown -R` 修复）；`host/bin/fakeroot` 硬编码容器路径（`make host-fakeroot-rebuild`）；RAUC 签名钥匙 root 600（chown 沿用，**勿重新生成密钥**否则验签断链）。
8. 换板复用 output 目录两个坑：别板 dtb 残留被 `haos-hook.sh` 通配全抄进 boot.vfat；只改 `uboot-boot.ush` 时 host-uboot-tools 不重建、boot.scr 仍是旧 fdtfile。对策：清残留 dtb/boot.scr → 强制重建 host-uboot-tools → 只重跑 target-post-image → 挂载 boot 分区核对清单。
9. 手写 U-Boot/内核补丁的 hunk 行数必须逐行核对——patch 容忍计数偏差但会**截断文件**，表现为 dtc "Unable parse input tree"。改完对原始 tarball `patch --dry-run` 验证。
10. 长构建容器 `--restart unless-stopped`，宿主重启续建不丢 stamp。

## 5. 主线内核（dev 分支）板级适配关键点

板级 DTS `rk3576-h96-m9s.dts` 针对主线 6.18 的实测要点：

1. **以太网**：主线不认 vendor 的 `snps,reset-gpio`；PHY 节点 `reset-gpios` 又晚于 of_mdio 扫描（"MDIO device at address N is missing"）。正解：给 `&gpio2` 加 **gpio-hog output-high**（pinctrl ~0.07s 释放复位，早于 ~0.5s 的 mdio 扫描）。PHY 参数：`reg=<0x1>`、`rgmii-rxid`、`tx_delay 0x20`、`clock_in_out="output"` + `ethm0_clk0_25m_out`。
2. **eMMC**：dtsi 自带 `supports-cqe`，主线 CQE 持续超时（erofs 读不到 inode、开机极慢）→ `/delete-property/ supports-cqe`；无 PMIC 描述 → `no-1-8-v` 钉 3.3V HS52 避开 HS200/1.8V 协商。
3. **uart2 冲突**：uart2m0 TX 是 GPIO1_C6，与 WiFi 电源脚（sdio_pwrseq reset-gpios）直接冲突，uart2 未用必须保持 disabled。
4. **sdmmc pwren**：dtsi 的 sdmmc `pinctrl-0` 自带 `sdmmc0_pwren` 组，板级另设 vmmc 稳压器占同脚时须在 `&sdmmc` 覆盖 pinctrl-0 去掉 pwren，否则 dwmmc probe 失败。
5. **蓝牙**：uart4 需 xfer/rtsn/ctsn 三组；`allwinner,sunxi-btlpm` 节点 + gpio1_C7 BT 复位 hog。
6. **串口 console**：cmdline `console=ttyS0,1500000n8 console=tty0 earlycon` + chosen `stdout-path="serial0:1500000n8"` + `&uart0 okay`（rk3576.dtsi 别名 serial0=&uart0）。
7. RK3576 `rk3576.dtsi` 已给 sdio/sdmmc/sdhci/uart2 默认 pinctrl，板级不重复声明、直接引用引脚组即可。

### U-Boot 复位键进下载模式修复链（主线 U-Boot）

四条件缺一不可：

1. `CONFIG_ADC` + `CONFIG_SARADC_ROCKCHIP`（rk3576 走 `rockchip,rk3588-saradc` fallback，12bit/8ch）；
2. 主线按 DM 名（=DT 节点名）前缀 `saradc` 匹配设备，内核 dtsi 节点叫 `adc@2ae00000` → 板级 `-u-boot.dtsi` `/delete-node/ &saradc` 后按 `saradc@2ae00000` 重建（okay + bootph-pre-ram）；
3. 主线 rockchip-saradc 驱动强制要 `vref-supply` 或 `vdd-microvolts`，节点加 `vdd-microvolts = <1800000>`；
4. `boot_mode.c` 打补丁优先解析 `/adc-keys` 节点（io-channels phandle 定位 + `adc_raw_to_uV` 换算比阈值）；`press-threshold-microvolt` 必须按实测设 **100000µV**（18mV/1.8V 之间留裕量），vendor 的 1750µV（≈raw 4）与主线默认 0~30 都出窗。

验证：上电按住 reset 串口出 `download key pressed, entering download mode`，USB 枚举 `2207:` 即可 rkdeveloptool 直烧。调试手法：U-Boot 命令行 `adc dev saradc@2ae00000; adc 1`。

## 6. 主线分支（dev）提交链

| 提交 | 说明 |
|---|---|
| `4048a9ea6` | 新增 AIC8800D80 SDIO WiFi/蓝牙 Buildroot 外置包 |
| `4dec472e4` | 新增 H96 Max M9（RK3576 电视盒）板级支持 |
| `69723f321` | 镜像文件名支持 IMAGE_SUFFIX（dev→`-mainline`） |
| `6d54e2429` | aic8800 源码包改 file:// 站点入库，支持 Actions |
| `b4b9f2fbb` | CI 本地构建 haos-builder 镜像，绕开 fork 推 ghcr 权限 |
| `b5ee4e8ed`→`389b34609` | 单分支自动发布 Job（试验，后删） |
| `07751f07c` | cleanup-all-runs.yml 手动清理工作流 |
| `cc2f56404`→`858278cec`→`3061e1df8`→`406bfb3dc` | merge-release.yml 合并发布链及三连修 |
| `f575a65aa` | 删除单分支自动发布 Job |
| `b083343a5` | 合并发布后自动清理旧 h96-* Release |

## 7. vendor 内核分支（vendor_6.1.172）

切厂商内核的动机：启用 rkmpp / RGA / NPU 完整媒体栈（主线 6.18 下 rkmpp 生态不可用）。
在 dev 全部提交之上追加：

| 提交 | 说明 |
|---|---|
| `55cd33202` | 切换厂商内核 6.1.172（`BR2_LINUX_KERNEL_CUSTOM_TARBALL` = armbian/linux-rockchip commit `6e485b9e…`，defconfig `rockchip_linux`，DTS 目录切 `dts-vendor`） |
| `ef8e27c02` | rootfs erofs 压缩改 LZMA（level 9）适配 6.1 内核 |
| `2a53d6e51` | 产物名 `-vendor` 后缀 |
| `3b7daa062`～`13b75bc9e` | CI/发布链与 dev 分支 cherry-pick 同步 |

**erofs 算法坑（核心教训）**：HAOS 默认 rootfs 按 erofs **zstd** 打包，但内核侧 erofs zstd 是主线 6.8 才并入。切 6.1 vendor 内核后镜像能引导内核但 ~7 秒 panic：`erofs: z_erofs_parse_cfgs: unidentified algorithms 8`（error -95，VFS 挂不上根分区，U-Boot 报 Failed to load kernel from any slot 循环重启）。修复：`BR2_TARGET_ROOTFS_EROFS_LZMA=y` + 内核 `CONFIG_EROFS_FS_ZIP_LZMA=y`，验证 `dump.erofs -s` 看 compr_algs。附带收益：lzma 版 img.xz 比 zstd 小约 10%。

**切旧内核四项配套**：① `BR2_PACKAGE_HOST_LINUX_HEADERS_CUSTOM_6_1` 对齐包头文件；② 板级 meta `PRUNE_FIRMWARE=false`（6.1 依赖的固件否则被裁剪）；③ vendor 内核补丁放独立目录 `patches-vendor` 追加进 `BR2_GLOBAL_PATCH_DIR`，不污染主线构建；④ cmdline 加 **`cma=512M`**——否则 mpp_service/rga/dma_heap 节点都在但大缓冲分配失败。

## 8. AIC8800D80 无线/蓝牙移植

- 主线无此驱动；`buildroot-external/package/aic8800` 外置包，源码必须用 **Armbian 打过 debian 补丁的 DKMS 树**（radxa-pkg/aic8800 原始 tag 在 6.18 下 cfg80211/timer API 编译报错）。
- 源码供给：打 tar.gz 提交进仓库，包 `SITE_METHOD=file://` 指向仓库内路径（Actions 无本地目录可用；原 `SITE_METHOD=local` 只为宿主省下载）。
- 双内核线服务：不同内核模块输出目录不同，**换内核必须 `make aic8800-dirclean` 再重建**，否则旧产物混入编译/加载错乱。
- 产出：`aic8800_bsp` / `aic8800_fdrv` / `aic8800_btlpm` 三模块 + 固件 `/lib/firmware/aic8800_fw/SDIO/aic8800D80`；蓝牙 `aic8800-bluetooth.service` 在 ttyS4 跑 hciattach。
- **上板实测（v10，全部通过）**：WiFi 固件加载正常、nmcli 扫 2.4G/5G 均可见、WPA2 实连与重启保持（5G 经 Supervisor API 固化）；蓝牙主线 `hci_uart` 标准 H4 + `hciattach any` 直接成功（hci0 UP RUNNING 零错误，**无需移植 vendor AIC H4 内核补丁**）；A2DP 闭环：bluez 扫描→pair/trust HUAWEI CM510 音箱成功，hassio_audio（PulseAudio 带 module-bluez5-*）自动出 a2dp_sink，paplay 时 sink 进 RUNNING。
- 注意：HAOS 宿主无 `iw`，无线检测用 `nmcli`。

## 9. 首启预置与网络配置

- **boot 分区 CONFIG 通道**：HAOS 自带 `/usr/sbin/haos-config` 每启早于 NetworkManager 读取 boot 分区（vfat）`CONFIG/` 目录，应用后自删。支持 network keyfile、timesyncd.conf、authorized_keys（自动起 dropbear，适合无屏调试）、modules/modprobe/udev；U 盘 `LABEL=CONFIG` 优先。本板已打 `cn.pool.ntp.org` + 有线 DNS 223.5.5.5/119.29.29.29（按 driver=stmmac 匹配、保留 DHCP）进镜像。
- **WiFi 固化必须走 Supervisor API**：手改/新建 NM profile 会被 Supervisor 收编改名再覆盖。正解：借用 core 容器 token `POST /network/interface/wlan0/update`，body `{"wifi":{"ssid":"…","auth":"wpa-psk","psk":"…"}}`（字段是 `auth` 不是 `type`，`mode` 被拒）；Terminal&SSH 插件容器没有 SUPERVISOR_TOKEN 注入，从 `homeassistant` 容器借。
- **组件镜像前缀**：新版 Supervisor（2026.12.4 实测）插件层 image 换中转已失效（plugins/base.py 每次启动强制 `image=default_image` 回写）；只有 Core 的 `/core/options` image 能持久。实测 ghcr.io 直连很快（observer 重拉 7 秒），组件层无需中转；Docker Hub 层用 rootfs-overlay 覆盖全局 daemon.json registry-mirrors。

## 10. 云端构建（GitHub Actions）fork 适配四处

1. **haos-builder 镜像**：个人命名空间 ghcr.io/xiaobao1980 无 write_package 权限，原"拉 ghcr builder"的 Job 改为工作流内直接 `docker build haos-builder:ci`。
2. **产物命名/上传**：`name.sh` 读 meta `IMAGE_SUFFIX`（dev→mainline、vendor→vendor），build.yaml upload 通配放宽 `*.img.xz`。实测 dev 约 315 MiB img + 178 MiB raucb，vendor 约 256/121 MiB。缓存命中后 dev ≈1 h、vendor ≈2 h。
3. **aic8800 源码 file:// 入库**（见 §8）。
4. **actions-lock**：每个工作流文件都要在 `actions.lock` 有条目（零 action 也要空条目 `'文件: []'`），新增工作流本地跑 `gh actions-lock` 重生成一起提交。

## 11. 发布链（Releases 治理）

- 最终形态：build.yaml 只构建不发布；**merge-release.yml**（手动触发，可带 tag_suffix）自动找 dev 与 vendor_6.1.172 最近成功 OS build run，curl token 下载 `haos_*` 产物，合成「Home Assistant OS <主版本> —— H96 Max M9 双内核版」Release（tag `h96-<主版本>-<日期>`，重名追加时分秒），**发布成功后自动删除其余 `h96-` 前缀旧 Release 及 tag**（Releases 页任何时刻只留最新一条；实测 run 52759844672 通过）。
- cleanup-all-runs.yml（手动 + 输入 YES）清历史 run 与产物——注意会连带删掉合并发布的来源，慎清。
- 上游遗留 2018 草稿 Release "0.1" 由 release-drafter push 时自动重建，**禁用该工作流**才根治。
- 踩坑三连（均有提交记录）：
  - 无 checkout 的 Job 里所有 gh 命令显式 `--repo "$GITHUB_REPOSITORY"`，否则 "fatal: not a git repository"；
  - **GITHUB_TOKEN 只能对触发分支可达的提交建 Release**，`--target` 指他分支 commit 报 403 "Resource not accessible by integration"（即使有 contents:write）→ 合并发布用 `--target "$GITHUB_SHA"`；
  - `gh api` 不支持 `--json`（那是 run view 的标志），过滤用 `--jq`；artifacts/{id}/zip 端点实际返回**原始文件流**而非 zip，`gh run download` 报 not a valid zip file → curl Bearer 直存改名，按 `size_in_bytes`/SHA256 核对。

## 12. 板端功能验证（vendor 镜像）

- **视频硬解**：`h264_rkmpp` / `hevc_rkmpp` 实测 430fps（14× 实时）。注意 rkmpp 只吃 NV12/YUV420：x265 默认把 testsrc 编成 gbrp(4:4:4) 会报 `MPP doesn't support codec 'hevc' with pix_fmt 'gbrp'`，测试流要 `-pix_fmt yuv420p`。
- **NPU/Frigate**（第三方冬瓜仓库 `gitcode.com/waxgourd/addons`，slug `frigate-rknpu`，镜像 `r.hassbus.com/wghaos/frigate:0.17.1-rk`）三层修复链：
  1. **镜像 /init 补丁**：Docker 对非特权容器在 `/sys/firmware` 挂 4k 只读 tmpfs mask → `/proc/device-tree` 悬空 → rknnlite 读不到 compatible 误走 ntp/adb 远程分支。`/init` 第 2 行注入 `umount /sys/firmware 2>/dev/null || true`（容器有 CAP_SYS_ADMIN），docker commit 回写同 tag。
  2. **Supervisor 权限**：新 Supervisor 加载项 manifest 的 `privileged` 语义是 capabilities 列表而非 bool，配不成 docker privileged；设备节点靠 `full_access:true` + 关闭保护模式。
  3. **apps.json 快照**：`devicetree:true` 对已安装加载项要同步改 supervisor 容器 `/data/apps.json` 的 system 段（键 `7eca76cc_frigate-rknpu`）；改 git 仓库副本无用；**supervisor 运行期会回写覆盖磁盘修改，改完立刻 `docker restart hassio_supervisor` 固化**。
- rknnlite 2.3.2 monkey-patch（stub `_check_container`/`_get_target_soc`/`_get_rknn_api_lib_path`/`_whether_device_use_ntb`）已固化在补丁镜像层。
- 验收证据：容器日志 `Successfully loaded RKNN model: deci-fp16-yolonas_s-rk3576-v2.3.2-2.rknn`；librknnrt 2.3.2 ↔ 驱动 0.9.8。
- HAOS 环境操作注意：宿主是 **s6**（无 systemd 无 systemd-run），大任务后台化必须 `sudo setsid` detach（普通 nohup 随 SSH 会话断开被清）；root 直登被禁、hassio 用户视角无 `/mnt/data`；os-agent sshd 不认宿主 authorized_keys（Mac→板免密不可达，改板上临时密钥反向连构建机）；无 SFTP 子系统（scp 不可用，ssh cat 流/base64）；root 管道 docker load 勿叠 `echo 口令|sudo -S`（截断数据流 unexpected EOF）。

## 13. 备份恢复体系（重刷不丢补丁）

- 补丁镜像 `docker save|gzip -1` 成品 1,587,248,390 B，SHA256 `65a8a12c…31da340`，双份：构建机 `~/backups/haos/` + Mac `~/Backups/haos/`（gzip -t 与两端哈希一致）。
- 配置快照（仅 Mac，含口令不进 git）：`apps.json.snapshot`（80b12edc…）、`frigate.yaml.snapshot`（0a87b593…，清洗版）。
- 关键 md5：镜像 `/init`=`fd7e0500…`、`rknn_lite.py`=`ac47751b…`（板原件=构建机验证=重刷导入三处一致）。
- 流程与脱敏脚本：`docs/h96-frigate-patch/`（README + patch-init.sh + backup-restore-image.sh）。
- **真机端到端恢复已验证（2026-12-31 重刷后）**：装加载项→docker load 补丁镜像（`/init` md5 一致）→ frigate.yaml 灌入→ apps.json devicetree 改 True + 重启 supervisor 固化 → 起 frigate → RKNN 模型加载成功、mosquitto/frigate 双 healthy、MQTT 无授权错误。恢复新坑：新装 apps.json `devicetree` 默认 False；store REST 安装 URL 全 404 → 走 SSH 容器 `ha addons install core_mosquitto`（core slug 带 `core_` 前缀）；**mosquitto 重装丢 frigate 账号**（`pw` 只剩 Supervisor 自动生成的 homeassistant/addons），需 API 补 logins（body 必须携带完整 options，`{"options":{…}}` 包裹）再 restart。

## 14. 踩坑速查表

| 症状 | 根因 | 对策 |
|---|---|---|
| MDIO device missing | 主线不认 snps,reset-gpio | gpio-hog output-high 早于 mdio 扫描 |
| erofs 读不到 inode/开机极慢 | eMMC CQE 超时 | delete supports-cqe + no-1-8-v |
| VFS 挂不上根 panic(-95) | 6.1 内核无 erofs zstd | ROOTFS_EROFS_LZMA + dump.erofs 校验 |
| rkmpp 大缓冲分配失败 | 无 CMA 保留 | cmdline `cma=512M` |
| 复位键不进下载模式 | 阈值出窗/节点名不匹配/saradc 缺 vref | §5 四条件 |
| rknnlite 走远程分支 | /sys/firmware tmpfs mask | /init umount 或 privileged（见 §16） |
| apps.json 改了被还原 | supervisor 运行期回写 | 改完立即 restart supervisor |
| Release 403 | token 跨分支限制 | `--target "$GITHUB_SHA"` |
| gh run download 非 zip | zip 端点回原始流 | curl 直存 + size 核对 |
| Actions 构建 Job 挂 2h 无进度 | dind 拉镜像僵死 | 预 load dind 镜像 |
| MQTT Not authorized | 重刷后 mosquitto logins 空 | options API 补 frigate 账号 |
| frigate 报 gbrp 不支持 | x265 默认 4:4:4 | 测试流 `-pix_fmt yuv420p` |
| nohup 后台任务随会话死 | s6 无 systemd | `sudo setsid` |

## 15. 版本迭代与刷写

镜像迭代 v1→v10（本地构建机直跑 → CI 云端出包），烧写走 fastboot/U-Boot 下载模式（rkdeveloptool），vendor 换内核时注意 A/B slot 与 boot.scr fdtfile 一致性；Releases 资产以 img.xz（dd）与 raucb（在线更新）双形态交付。

## 16. 遗留待办

1. **摄像头 RTSP 接入**：frigate.yaml `cameras.video.inputs.path` 目前为空占位（这是板端 `Unable to read frames from ffmpeg` 的唯一原因，非回归）。
2. **home.mjs 授权路线（已调查、经用户决定放弃，2027-01-02）**：设想是 supervisor 侧直接给 frigate-rknpu 授权（如 `systempaths=unconfined` 解 `/sys/firmware` mask），用冬瓜仓库原版镜像替代 /init 补丁。调查结论：新版 Supervisor 根本没有 home.mjs——加载项已改名 "app"，容器构建逻辑在 **`supervisor/docker/app.py`**（`security_opt` 属性 ~331 行、`capabilities` ~393 行、`_run` 传参 ~740-790 行，基类 `interface.py` 默认 `seccomp=unconfined`）；但容器内 root（uid=0、privileged=true）也无法写 `/usr/src/supervisor`——宿主 **AppArmor `hassio-supervisor` (enforce) profile 保护源码目录**（SecurityOpt 实测 `["apparmor=hassio-supervisor","label=disable"]`），注入需先动宿主 profile，代价与风险高于收益。现行有效方案仍是 §12 的镜像补丁链（已端到端验证）。
3. **生产选型**：主线 6.18.70（生态新、无硬解）vs vendor 6.1.172（媒体栈全）长期方案未定；tsadc 校准 trim 未做。
4. Releases 自动清理的"真实删除"路径尚差一次带旧版发布触发（逻辑已跑通，当次无旧版可删）。

## 17. 外部链接

- fork 仓库：https://github.com/xiaobao1980/haos-Rockchip （dev / vendor_6.1.172）
- 双内核 Release：https://github.com/xiaobao1980/haos-Rockchip/releases/tag/h96-19.1-20261230
- 清理工作流参照：https://github.com/xiaobao1980/armbian-custom-builds/blob/main/.github/workflows/cleanup-all-runs.yml
- 冬瓜加载项仓库：https://gitcode.com/waxgourd/addons
- 补丁/备份手册：`docs/h96-frigate-patch/`
