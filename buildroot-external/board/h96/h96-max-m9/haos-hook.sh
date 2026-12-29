#!/bin/bash
# shellcheck disable=SC2155

function haos_pre_image() {
    local BOOT_DATA="$(path_boot_dir)"

    cp "${BINARIES_DIR}/boot.scr" "${BOOT_DATA}/boot.scr"
    cp "${BINARIES_DIR}"/*.dtb "${BOOT_DATA}/"

    cp "${BOARD_DIR}/boot-env.txt" "${BOOT_DATA}/haos-config.txt"
    cp "${BOARD_DIR}/cmdline.txt" "${BOOT_DATA}/cmdline.txt"

    # One-shot provisioning read by haos-config on first boot (DNS, NTP, SSH)
    if [ -d "${BOARD_DIR}/CONFIG" ]; then
        rm -rf "${BOOT_DATA}/CONFIG"
        cp -r "${BOARD_DIR}/CONFIG" "${BOOT_DATA}/CONFIG"
    fi
}


function haos_post_image() {
    convert_disk_image_xz
}

