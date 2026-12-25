# Copyright (c) 2016, prpl Foundation
#
# Permission to use, copy, modify, and/or distribute this software for any purpose with or without
# fee is hereby granted, provided that the above copyright notice and this permission notice appear
# in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE
# INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE
# FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
# LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
# ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
#
# Author: Nils Koenig <openwrt@newk.it> 

include $(TOPDIR)/rules.mk

PKG_NAME:=wifischedule
PKG_VERSION:=1.1.0
PKG_RELEASE:=10
PKG_LICENSE:=PRPL

PKG_MAINTAINER:=Nils Koenig <openwrt@newk.it> 

include $(INCLUDE_DIR)/package.mk

define Package/wifischedule
  SUBMENU:=Wireless
  TITLE:=Turns WiFi on and off according to a schedule
  SECTION:=net
  CATEGORY:=Network
  DEPENDS:=+uci +libuci +ubus +wifi-scripts +ucode +ucode-mod-nl80211
  EXTRA_DEPENDS:=libuci (>=2025.12.02~66127cd7-r3), wifi-scripts (>=1.0-r13), busybox (>=1.38.0-r4), ucode-mod-nl80211 (>=2026.10.18~d2e8b8d2-r4)
endef

define Package/wifischedule/description
Turns WiFi on and off according to a schedule defined in UCI.
endef

define Package/wifischedule/conffiles
/etc/config/wifi_schedule
endef

define Build/Prepare
	$(INSTALL_DIR) $(PKG_BUILD_DIR)
	$(CP) ./src/* $(PKG_BUILD_DIR)/
endef

define Build/Configure
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) \
		-o $(PKG_BUILD_DIR)/wifischedule-rfkill $(PKG_BUILD_DIR)/rfkill.c -luci
endef

define Package/wifischedule/install
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/wifischedule-rfkill $(1)/usr/libexec/wifischedule-rfkill
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./net/usr/bin/wifi_schedule.sh $(1)/usr/bin/wifi_schedule.sh
	$(INSTALL_DIR) $(1)/usr/share/wifischedule
	$(INSTALL_DATA) ./net/usr/share/wifischedule/time.sh $(1)/usr/share/wifischedule/time.sh
	$(INSTALL_DATA) ./net/usr/share/wifischedule/stations.uc $(1)/usr/share/wifischedule/stations.uc
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./net/etc/config/wifi_schedule $(1)/etc/config/wifi_schedule
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./net/etc/init.d/wifi_schedule $(1)/etc/init.d/wifi_schedule
endef

define Package/wifischedule/postinst
#!/bin/sh
# check if we are on real system
if [ -z "$${IPKG_INSTROOT}" ] && [ "$${PKG_UPGRADE}" != 1 ]; then
	echo "Enabling rc.d symlink for wifischedule"
	/etc/init.d/wifi_schedule enable
fi
exit 0
endef

$(eval $(call BuildPackage,wifischedule))
