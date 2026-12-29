################################################################################
#
# AIC8800 SDIO WiFi/BT combo (AIC8800D80 on the H96 Max M9)
#
################################################################################

# Local copy of the Armbian DKMS tree (radxa-pkg/aic8800 tag
# 5.0+git20260123.5f7be68d-12 plus its debian patches), the exact source that
# compiled clean against 6.18.70. The raw github tag archive is missing those
# patches and fails on the 6.18 cfg80211/timer APIs. SITE_METHOD=local makes
# buildroot rsync this directory into the build tree, so keep it stripped of
# *.o/.cmd/*.ko leftovers.
AIC8800_VERSION = 5.0+git20260123.5f7be68d-12-haos1
AIC8800_SITE = /home/xiaobao/dist/aic8800-src
AIC8800_SITE_METHOD = local
AIC8800_LICENSE = GPL-2.0 (driver), Proprietary (firmware)

AIC8800_MODULE_SUBDIRS = SDIO/driver_fw/driver/aic8800

# The modules hard-code this firmware root (aic8800_bsp/Makefile:
# CONFIG_AIC_FW_PATH = "/lib/firmware/aic8800_fw/SDIO"), so mirror the
# upstream layout and ship only the D80 chip files.
define AIC8800_INSTALL_FIRMWARE
	mkdir -p $(TARGET_DIR)/lib/firmware/aic8800_fw/SDIO/aic8800D80
	cp -f $(@D)/SDIO/driver_fw/fw/aic8800D80/* \
		$(TARGET_DIR)/lib/firmware/aic8800_fw/SDIO/aic8800D80/
endef
AIC8800_POST_INSTALL_TARGET_HOOKS += AIC8800_INSTALL_FIRMWARE

define AIC8800_INSTALL_BT_SERVICE
	$(INSTALL) -D -m 0644 \
		$(BR2_EXTERNAL_HAOS_PATH)/package/aic8800/aic8800-bluetooth.service \
		$(TARGET_DIR)/usr/lib/systemd/system/aic8800-bluetooth.service
	$(INSTALL) -d $(TARGET_DIR)/etc/systemd/system/haos-hardware.target.wants
	ln -sf /usr/lib/systemd/system/aic8800-bluetooth.service \
		$(TARGET_DIR)/etc/systemd/system/haos-hardware.target.wants/aic8800-bluetooth.service
	echo aic8800_fdrv > $(TARGET_DIR)/etc/modules-load.d/aic8800.conf
	echo hci_uart >> $(TARGET_DIR)/etc/modules-load.d/aic8800.conf
endef
AIC8800_POST_INSTALL_TARGET_HOOKS += AIC8800_INSTALL_BT_SERVICE

$(eval $(kernel-module))
$(eval $(generic-package))
