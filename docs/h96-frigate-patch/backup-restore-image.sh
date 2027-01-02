#!/bin/sh
# 备份（板上导出）与恢复（新系统导入）打好补丁的 frigate-rk 镜像
# 备份：BOARD_PASS='板子口令' sh save-frigate-image.sh
# 恢复：把 frigate-0.17.1-rk-patched.tar.gz 拷到新板 /tmp 后
#       BOARD_PASS='板子口令' FILE=/tmp/frigate-0.17.1-rk-patched.tar.gz sh save-frigate-image.sh restore
set -e
S=r.hassbus.com/wghaos/frigate:0.17.1-rk
OUT=${OUT:-/tmp/frigate-0.17.1-rk-patched.tar.gz}
if [ "$1" = "restore" ]; then
  # 前提：加载项已安装（Supervisor 已建好引用），先停加载项再导入
  echo "$BOARD_PASS" | sudo -S true           # 预认证，后续管道不再需要 stdin
  sudo gzip -dc "$FILE" | sudo docker load
  echo "LOAD_DONE 重启加载项即可，无需再跑 patch-init.sh"
else
  echo "$BOARD_PASS" | sudo -S docker save "$S" | gzip -1 > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
  sha256sum "$OUT" | tee "$OUT.sha256"
  ls -l "$OUT"
fi
