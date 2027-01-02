# H96 Max M9 Frigate NPU 加载项补丁与备份恢复

> 口令一律用环境变量 `BOARD_PASS` 传入，禁止写进本目录任何文件。
> 本目录内容属于本地资料，不随 fork 分支推送（含内网拓扑信息）。

## 补丁原理（vendor HAOS 6.1.172 实测有效）

- **根因**：Docker 对非特权容器在 `/sys/firmware` 挂 4k 只读 tmpfs mask，
  `/proc/device-tree` 悬空 → rknnlite 读不到 `compatible` 误走 ntp/adb 远程分支。
- **镜像补丁（`patch-init.sh`）**：在 `/init` 第 2 行注入
  `umount /sys/firmware 2>/dev/null || true`（容器有 CAP_SYS_ADMIN，解掉 mask 后
  真实设备树直接可见，能读到 `h96,h96-max-m9 rockchip,rk3576`），然后
  `docker commit` 回写同名 tag `r.hassbus.com/wghaos/frigate:0.17.1-rk`。
- **rknnlite 2.3.2 monkey-patch**（stub `_check_container` / `_get_target_soc` /
  `_get_rknn_api_lib_path` / `_whether_device_use_ntb`）已在当前镜像层内
  （md5 与运行容器一致，实测 NPU 可用），**镜像备份恢复后无需重打**。
- **加载项配置**：manifest `devicetree:true` + `full_access:true`；已安装加载项需
  同步改 Supervisor 安装态快照 `apps.json` 里 frigate 条目加 `devicetree: true`
  （取法：`docker exec hassio_supervisor cat /data/apps.json`，顶层为 user/system 两段）；
  Supervisor 需关闭保护模式。
- **验证**：容器日志出现 `Successfully loaded RKNN model`；
  检测事件通 MQTT（`/config/frigate.yaml` 的 mqtt 段 + `user: frigate`）。

## 备份（当前系统做一次）

```sh
BOARD_PASS='…' sh backup-restore-image.sh          # 板上生成 /tmp/frigate-0.17.1-rk-patched.tar.gz
```
产物（约 1.5 GB）拷离板子双份：Mac 一份 + 构建机 <构建机IP> 一份，记录 sha256。
另导出两份配置快照（均只留 Mac `~/Backups/haos/`，含口令不进 git）：
- `frigate.yaml.snapshot`：`docker exec <frigate容器> cat /config/frigate.yaml`
- `apps.json.snapshot`：`docker exec hassio_supervisor cat /data/apps.json`
  （7eca76cc_frigate-rknpu 条目已核验 devicetree/full_access/privileged 齐全）

## 新系统恢复（重刷后）

1. HAOS 首启完成，Supervisor 关保护模式；
2. 添加冬瓜加载项仓库 → 安装 frigate-rknpu（此时拉到的是**未打补丁**原镜像）；
3. 二选一：
   - **推荐**：停加载项 → `BOARD_PASS='…' FILE=/tmp/frigate-0.17.1-rk-patched.tar.gz sh backup-restore-image.sh restore` → 起加载项（补丁已在镜像内）；
   - 或只跑 `BOARD_PASS='…' sh patch-init.sh`（rknnlite 层若缺需另行补，不保证完整）；
4. 改安装态快照：把备份的 `apps.json.snapshot` 里 `7eca76cc_frigate-rknpu` 条目的
   `devicetree/full_access/privileged` 三字段抄回新系统的
   `docker exec hassio_supervisor cat /data/apps.json`（整文件覆盖有风险，别直接灌）；
   **注意**：新 Supervisor 装出来的条目 `devicetree` 默认 `False`（privileged 13 项与
   full_access 一般一致，逐一对比即可），且 supervisor 运行期会把内存态**回写覆盖**
   磁盘修改——改完必须立刻 `docker restart hassio_supervisor` 固化，重启后回读确认
   `system` 段 `devicetree=True` 再往下走；
5. 恢复 `/config/frigate.yaml`（mqtt 凭据、摄像头 inputs）：base64 推板后
   `docker cp` 进 supervisor 容器 `/data/app_configs/7eca76cc_frigate-rknpu/frigate.yaml`；
6. 重启加载项（supervisor API `POST /addons/7eca76cc_frigate-rknpu/start`），
   日志确认 `Successfully loaded RKNN model` 即恢复完毕。

## 真机恢复实测备注（2026-12-31 重刷后端到端验证）

- **mosquitto 重装丢账号**：重刷后新装 mosquitto 的 `logins` 为空（`pw` 文件只剩
  Supervisor 自动生成的 `homeassistant`/`addons`，随机明文口令见 supervisor 容器
  `/data/apps/data/core_mosquitto/system_user.json`），必须把 `frigate` 账号补回，
  否则 frigate 持续 `MQTT Not authorized`。补法（supervisor API，**body 必须携带
  完整 options**，缺字段会被 schema 拒）：以 `{"options": {...原 options.json,
  "logins":[{"username":"frigate","password":"…"}]}}` POST
  `/addons/core_mosquitto/options`，再 POST `/restart`。注意新版布局加载项配置在
  `/data/apps/data/{slug}/options.json`，不在 `/data/app_configs/`。
- **mosquitto 安装**：新版 Supervisor 的 store REST API 各安装 URL 变体全部 404，
  走 SSH 加载项容器里的 ha CLI：`docker exec app_a0d7b954_ssh ha addons install core_mosquitto`
  （core 仓库 slug 带 `core_` 前缀）。API 添加仓库的 body 字段是 `{"repository": ...}`
  不是 `source`。
- **"no supervisor internet connection" 报错**多为连接检测缓存（fake-ip 代理挡 ICMP
  但 HTTPS 实际 200），稍后重试即通过。
- **ha CLI / docker save 等大任务**：HAOS 宿主是 s6（无 systemd-run），普通 `nohup`
  管道会随 SSH 会话断开被清理，须 `sudo setsid` 从 root 侧 detach；包装脚本命令行
  要避开与 `pgrep -f`/`pkill -f` 模式同串（否则自杀）。
- **root 视角无需 sudo**，但板上 hassio 用户 SSH 会话里 `/mnt/data` 不可见、root 直登
  被禁；大文件传输用板上生成的临时密钥反向连构建机（os-agent sshd 不认宿主
  authorized_keys，Mac→板免密走不通）；HAOS 无 SFTP 子系统，scp 不可用，用 ssh cat 流。
- **docker load 管道**：root 执行版直接 `ssh ... "cat FILE" | gzip -dc | docker load`
  即可，别再叠 `echo 口令 | sudo -S`（会把数据流截断，报 unexpected EOF）。

## 历史脚本参考

原始打补丁过程脚本（`fiximg.sh` → `fiximg10.sh` → `fiximg11.sh` 演进链）保存在调试机
`/tmp/h96chk/`，最终有效形态即本目录 `patch-init.sh` 一步。
