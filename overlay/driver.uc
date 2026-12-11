/*
 * Copyright (C) 2025  chasey-dev <ellenyoung0912@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
 */
'use strict';

import { log } from 'mtwifi.utils';
import { defs } from 'mtwifi.defaults';
import * as fs from 'fs';

// ==========================================
// iface Operations
// ==========================================

// timeout waiting for iface
export function wait_for_iface(ifname) {
	if (!ifname) return false;
	let max_retries = 20;

	let sys_path = `/sys/class/net/${ifname}`;

	for (let i = 0; i < max_retries; i++) {
		if (fs.access(sys_path)) {
			return true;
		}
		sleep(100);
	}
    log.error(`[Driver] Timeout waiting for ${ifname}`);
	return false;
};

// set vif up
export function ifup(ifname) {
	if (wait_for_iface(ifname)) {
		let result = system(`ifconfig ${ifname} up`);
		log.notice(`[Driver] ifconfig up ${ifname}`);
		if (result == 0 && (ifname == "ra0" || ifname == "rax0") &&
		    trim(fs.readfile("/tmp/sysinfo/board_name") || "") == "oray,x1-pro") {
			if (ifname == "ra0") {
				// Channel 3 starts at 22 dBm for all four CCK rates.
				system("LC_ALL=C iwconfig ra0 | grep -q 'Mode:Master.*Frequency:2[.]422 GHz' && " +
				       "iwpriv ra0 set TxPowerBoostCtrl=0:0:0:4:22:22:22:22");
			} else {
				// Channel 64 starts at 21.5 dBm for OFDM 6–18 Mbps.
				system("LC_ALL=C iwconfig rax0 | grep -q 'Mode:Master.*Frequency:5[.]32 GHz' && " +
				       "iwpriv rax0 set TxPowerBoostCtrl=1:1:0:8:23:23:23:23:0:0:0:0");
			}
		}
	}
};

// set vif down
export function ifdown(ifname) {
	if (wait_for_iface(ifname)) {
		system(`ifconfig ${ifname} down`);
		log.notice(`[Driver] ifconfig down ${ifname}`);
	}
};

// get port status
export function get_vif_status(ifname) {
	let flags = fs.readfile(`/sys/class/net/${ifname}/flags`);
	// return 1:UP, 0:DOWN / not exist
	return (flags & 0x1);
};

// check if vif is inited
export function is_vif_inited(ifname){
	let vif_path = `/sys/class/net/${ifname}/address`;
	if (!fs.access(vif_path)) {
		// stay true if not exist, to prevent later operations
		log.error(`[Driver] is_vif_inited: ${ifname} not found!!!`);
		return true;
	}

	let mac = trim(fs.readfile(vif_path));
	let is_inited = mac && mac != "00:00:00:00:00:00";

	log.debug(`[Driver] is_vif_inited: ${ifname}, mac: ${mac}, is_inited: ${is_inited}`);
	return is_inited;
};

// scan all active vifs belongs to current device
// use to find vifs needed to be DOWN
export function scan_related_vifs(dev) {
	let sys_ifs = fs.lsdir("/sys/class/net");
	let targets = [];

	// regex expressions:
	// main_ifname (ra0) -> ^ra0$
	// ext_ifname (ra)   -> ^ra[0-9]+$
	// apcli_ifname (apcli) -> ^apcli[0-9]+$

	let patterns = [];

	if (dev.main_ifname)
		push(patterns, regexp(`^${dev.main_ifname}$`));

	if (dev.ext_ifname)
		push(patterns, regexp(`^${dev.ext_ifname}[0-9]+$`));

	if (dev.apcli_ifname) 
		push(patterns, regexp(`^${dev.apcli_ifname}[0-9]+$`));

	for (let ifname in sys_ifs) {
		if (get_vif_status(ifname)) {
			for (let pat in patterns) {
				if (match(ifname, pat)) {
					push(targets, ifname);
					break;
				}
			}
		}
	}
	return targets;
};

// ==========================================
// Driver Operations (modules / iwpriv)
// ==========================================

// ! this is DOWN sequence !
const DRIVERS = ["mtk_warp_proxy", "mtk_warp", "mt_wifi"];

// check if drivers were installed as modules
export function is_kmod() {
	if (!fs.access(`/sys/module/mt_wifi`)) {
		log.error(`[Driver] mt_wifi is buit-in. Install as kmod(s)!!`);
		return false;
	}

	return true;
};

// hard reset driver modules
export function reload() {	
	// uninstall
	for (let drv in DRIVERS) system(`rmmod ${drv}`);
	log.notice("[Driver] Removing Kernel Modules...");

	sleep(2000);

	// install
	for (let drv in reverse(DRIVERS)) system(`modprobe ${drv}`);
	log.notice("[Driver] Installing Kernel Modules...");

	sleep(1000);
};

// iwpriv exec wrapper
export function exec_iwpriv(ifname, key, val) {
	let cmd = `iwpriv ${ifname} set ${key}=${val}`;
	log.debug(`[iwpriv] ${cmd}`);
	system(cmd);
};

// trigger ApCli reconnect
export function trigger_apcli(ifname) {
	exec_iwpriv(ifname, "ApCliEnable", "1");
	exec_iwpriv(ifname, "ApCliAutoConnect", "3");
};

// ==========================================
// Special HW Logics
// ==========================================

// init DBDC main card
// in DBDC cards, init main card first,
// set main iface DOWN and UP
export function init_dbdc_card(ifname) {
	log.notice(`[Driver] Init main vif of DBDC main card: ${ifname}...`);
	ifup(ifname);
	sleep(1000);
	ifdown(ifname);
	log.notice(`[Driver] Init main vif of DBDC main card done!!!`);
};

// apply runtime Hooks
// set iwpriv settings
export function apply_runtime_hooks(iface_cfg, mtwifi_ifname) {
	switch(iface_cfg.mode) {
		case "ap":
			for (let uci_k, v in defs.IWPRIV_AP_CFGS) {
				// v[0]=cmd, v[1]=default
				let val = iface_cfg[uci_k] || v[1];
				exec_iwpriv(mtwifi_ifname, v[0], val);
			}
			break;
		case "sta":
			trigger_apcli(mtwifi_ifname);
			break;
	}
};
