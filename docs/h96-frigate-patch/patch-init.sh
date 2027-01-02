#!/bin/sh
# 在 HAOS 板卡上执行：给 frigate-rk 镜像的 /init 打设备树补丁（重刷后恢复用）
# 用法：BOARD_PASS='板子hassio口令' sh patch-init.sh
# 前提：docker 里已有未打补丁的 r.hassbus.com/wghaos/frigate:0.17.1-rk
#       （首次安装加载项后 Supervisor 已自动拉好）
set -e
S=r.hassbus.com/wghaos/frigate:0.17.1-rk
echo "$BOARD_PASS" | sudo -S docker rm -f wgpatch 2>/dev/null || true
echo "$BOARD_PASS" | sudo -S docker create --name wgpatch "$S" >/dev/null
echo "$BOARD_PASS" | sudo -S docker cp wgpatch:/init /tmp/init.wg
# 原始 /init 会检测 -d /sys/firmware/devicetree（被 docker tmpfs mask 后仍存在但为空）；
# 第 2 行注入 umount 解除 mask，让真实设备树直接可见
grep -q "umount /sys/firmware" /tmp/init.wg && { echo ALREADY_PATCHED; exit 0; }
sed -i '1a\umount /sys/firmware 2>/dev/null || true' /tmp/init.wg
echo "---PATCHED_HEAD---"
head -3 /tmp/init.wg
echo "$BOARD_PASS" | sudo -S docker cp /tmp/init.wg wgpatch:/init
echo "$BOARD_PASS" | sudo -S docker commit wgpatch "$S" >/dev/null
echo "$BOARD_PASS" | sudo -S docker rm wgpatch
echo PATCH_DONE
