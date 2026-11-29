#
# Copyright (C) 2026 gooyjq
#
# This is free software, licensed under the GNU General Public License v2.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-online-upgrade
PKG_VERSION:=1.1.5
PKG_RELEASE:=2
# 版本约定：每次提交 PKG_RELEASE +1（1.0.0-r1 ~ r9）；
# 达到 r10 时 PKG_VERSION 末位 +1（1.0.0 -> 1.0.1），PKG_RELEASE 重置为 1。
# 默认构建类型为 ipk，后续在 CI 中可通过修改 .config 生成 apk
PKG_BUILD_TYPE ?= ipk

PKG_MAINTAINER:=gooyjq <gooyjq@users.noreply.github.com>
PKG_LICENSE:=GPL-2.0-only
PKG_LICENSE_FILES:=LICENSE

LUCI_DEPENDS:=+curl +jsonfilter

include $(INCLUDE_DIR)/package.mk
include $(TOPDIR)/feeds/luci/luci.mk

define Package/luci-app-online-upgrade
	SECTION:=luci
	CATEGORY:=LuCI
	SUBMENU:=3. Applications
	TITLE:=Firmware online upgrade from GitHub
	PKGARCH:=all
	DEPENDS:=$(LUCI_DEPENDS)
endef

define Package/luci-app-online-upgrade/description
	Automatically check and upgrade ImmortalWrt/OpenWrt firmware
	from GitHub Releases. Supports custom repository, release tag,
	download proxy, and configuration preservation.
endef

# ---------------------------------------------------------------------------
# /etc/config/online-upgrade 是配置文件。
#
# 不声明 conffiles 时，opkg 把它当普通数据文件：升级时先随旧包删除、再解出包内
# 默认值，用户设置的仓库、标签、直链、代理全部丢失（postrm 里的 PKG_UPGRADE
# 守卫只能挡住我们自己删，挡不住包管理器的文件处理）。
#
# 声明后 opkg 会先备份用户改过的版本（<file>-opkg.backup），解包后换回，并把包内
# 默认值留作 /etc/config/online-upgrade-opkg。apk 不读 per-package conffiles，
# 它用内置的 +etc 保护，效果相近；此声明在 apk 上只影响 sysupgrade 的备份清单。
#
# 注意：仅此还不够 —— uci-defaults 必须在 postinst 阶段保持幂等，见
# root/etc/uci-defaults/99-online-upgrade。
# ---------------------------------------------------------------------------
define Package/luci-app-online-upgrade/conffiles
/etc/config/online-upgrade
endef

define Build/Prepare
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/luci-app-online-upgrade/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./root/usr/bin/online-upgrade.sh $(1)/usr/bin/online-upgrade.sh

	$(INSTALL_DIR) $(1)/www/cgi-bin
	$(INSTALL_BIN) ./root/www/cgi-bin/online-upgrade-restore $(1)/www/cgi-bin/online-upgrade-restore

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./root/etc/config/online-upgrade $(1)/etc/config/online-upgrade

	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	$(INSTALL_DATA) ./root/lib/upgrade/keep.d/online-upgrade $(1)/lib/upgrade/keep.d/online-upgrade

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./root/etc/uci-defaults/99-online-upgrade $(1)/etc/uci-defaults/99-online-upgrade
	$(INSTALL_BIN) ./root/etc/uci-defaults/90-online-upgrade-auto $(1)/etc/uci-defaults/90-online-upgrade-auto

	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller/admin_system
	$(INSTALL_DATA) ./root/usr/lib/lua/luci/controller/admin_system/online_upgrade.lua \
		$(1)/usr/lib/lua/luci/controller/admin_system/online_upgrade.lua

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/luci-app-online-upgrade.json \
		$(1)/usr/share/luci/menu.d/luci-app-online-upgrade.json

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/luci-app-online-upgrade.json \
		$(1)/usr/share/rpcd/acl.d/luci-app-online-upgrade.json

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/system
	$(INSTALL_DATA) ./root/www/luci-static/resources/view/system/online-upgrade.js \
		$(1)/www/luci-static/resources/view/system/online-upgrade.js
endef

define Package/luci-app-online-upgrade/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	# 现代 OpenWrt 已移除 lua 时代的 /lib/functions/luci.sh，改为刷新 LuCI 缓存
	rm -f /tmp/luci-indexcache
	[ -f /etc/init.d/luci ] && /etc/init.d/luci reload
	exit 0
}
endef

# ---------------------------------------------------------------------------
# 卸载清理
#
# 1) 删除 /etc/config/online-upgrade：它是本包安装的配置文件，卸载后残留会让
#    日后重装静默继承旧值（仓库、标签、直链、代理等）。声明 conffiles 之后，
#    opkg 卸载时会跳过「修改过的 conffile」（opkg_remove.c 的 Not deleting
#    modified conffile），所以这里的 rm 是必需的兜底，不是可选清理。
#    同时清掉升级冲突时留下的旁路文件：opkg 把包内默认值写成 <file>-opkg
#    （备份是 <file>-opkg.backup），apk 写成 <file>.apk-new。
# 2) 注销 OpenWrt（LuCI）的登录会话：会话保存在 rpcd 内存里，卸载本身不会动它，
#    不主动注销的话旧登录态会一直留到超时。延迟两秒再销毁 —— 卸载通常从 LuCI
#    的软件包页发起，立刻销毁当前会话会让「卸载成功」的响应发不回浏览器。
#    全零会话是未认证会话（登录页用），跳过。
# 3) 清掉 LuCI 的索引/模块缓存，避免卸载后菜单仍然显示。
#
# opkg 升级时同样会调用 postrm（PKG_UPGRADE=1），升级必须保留配置；apk 的
# post-deinstall 只在真正卸载时执行。
# ---------------------------------------------------------------------------
define Package/luci-app-online-upgrade/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ "$${PKG_UPGRADE}" = "1" ] && exit 0

rm -f /etc/config/online-upgrade
rm -f /etc/config/online-upgrade-opkg /etc/config/online-upgrade-opkg.backup
rm -f /etc/config/online-upgrade.apk-new
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

(
	sleep 2
	command -v ubus >/dev/null 2>&1 || exit 0
	ubus call session list 2>/dev/null |
		sed -n 's/.*"ubus_rpc_session": *"\([0-9a-f]\{32\}\)".*/\1/p' |
		while read -r sid; do
			[ "$$sid" = '00000000000000000000000000000000' ] ||
				ubus call session destroy "{\"ubus_rpc_session\":\"$$sid\"}" >/dev/null 2>&1
		done
) </dev/null >/dev/null 2>&1 &

exit 0
endef

$(eval $(call BuildPackage,luci-app-online-upgrade))
